import Foundation

/// Rewrites recoverable feed date *element* text into FeedKit-parseable forms
/// **before** `FeedParser(data:)`, so FeedKit itself populates `Date?`.
///
/// CDATA and comments are masked first so nested `<item>` / `<pubDate>`
/// inside description/content never become rewrite targets — unlike the old
/// index-zip scrape over non-greedy item blocks.
///
/// When no date text is rewritten, the original bytes are returned unchanged
/// so non-UTF-8 encodings (e.g. ISO-8859-1) keep declaration and body aligned.
/// After a rewrite the document is emitted as UTF-8 and any XML `encoding=`
/// declaration is updated to match.
enum FeedDateNormalizer {
  /// Returns feed bytes with RSS/Atom date element text canonicalized when
  /// `FeedDateParser` can interpret them. JSON Feed bytes are returned unchanged
  /// (JSON coalesce via `RawFeedDateExtractor` remains the recovery path).
  static func normalizeDates(in data: Data) -> Data {
    guard looksLikeXML(data) else { return data }
    guard var xml = decodeXMLString(data) else { return data }

    var cdataStore: [String] = []
    xml = maskSections(
      in: xml,
      pattern: "<!\\[CDATA\\[[\\s\\S]*?\\]\\]>",
      store: &cdataStore,
      tokenPrefix: "FEEDDATE_CDATA"
    )

    var commentStore: [String] = []
    xml = maskSections(
      in: xml,
      pattern: "<!--[\\s\\S]*?-->",
      store: &commentStore,
      tokenPrefix: "FEEDDATE_COMMENT"
    )

    var didRewrite = false
    xml = rewriteDateElements(in: xml, tag: "pubDate", style: .rfc822, didRewrite: &didRewrite)
    xml = rewriteDateElements(in: xml, tag: "published", style: .rfc3339, didRewrite: &didRewrite)
    xml = rewriteDateElements(in: xml, tag: "updated", style: .rfc3339, didRewrite: &didRewrite)

    xml = unmaskSections(in: xml, store: commentStore, tokenPrefix: "FEEDDATE_COMMENT")
    xml = unmaskSections(in: xml, store: cdataStore, tokenPrefix: "FEEDDATE_CDATA")

    // No date rewrite → pass original bytes through (preserves latin1 etc.).
    guard didRewrite else { return data }

    xml = alignEncodingDeclarationToUTF8(xml)
    return Data(xml.utf8)
  }

  // MARK: - Private

  private enum EmitStyle {
    case rfc822
    case rfc3339
  }

  private static func looksLikeXML(_ data: Data) -> Bool {
    guard let head = String(data: data.prefix(256), encoding: .utf8)
      ?? String(data: data.prefix(256), encoding: .isoLatin1)
    else { return false }
    let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("{") { return false }
    if trimmed.hasPrefix("<") { return true }
    let lower = trimmed.lowercased()
    return lower.contains("<rss") || lower.contains("<feed") || lower.contains("<rdf:rdf")
  }

  private static func decodeXMLString(_ data: Data) -> String? {
    if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
    return String(data: data, encoding: .isoLatin1)
  }

  /// After rewriting date text we always emit UTF-8 bytes; keep the prologue
  /// `encoding=` attribute consistent so declaration-honoring parsers do not
  /// mojibake non-ASCII content.
  private static func alignEncodingDeclarationToUTF8(_ xml: String) -> String {
    guard let regex = try? NSRegularExpression(
      pattern: "(<\\?xml\\b[^>]*?\\bencoding\\s*=\\s*)([\"'])[^\"']*\\2",
      options: [.caseInsensitive]
    ) else { return xml }
    let ns = xml as NSString
    let searchRange = NSRange(location: 0, length: min(ns.length, 512))
    guard let match = regex.firstMatch(in: xml, range: searchRange),
          match.numberOfRanges >= 3
    else { return xml }
    let prefix = ns.substring(with: match.range(at: 1))
    let quote = ns.substring(with: match.range(at: 2))
    let replacement = "\(prefix)\(quote)UTF-8\(quote)"
    guard let range = Range(match.range, in: xml) else { return xml }
    var result = xml
    result.replaceSubrange(range, with: replacement)
    return result
  }

  /// Placeholders must not resemble CDATA or XML comments, so later masks
  /// do not swallow earlier tokens.
  private static func token(_ prefix: String, index: Int) -> String {
    "___" + prefix + "_" + String(index) + "___"
  }

  private static func maskSections(
    in xml: String,
    pattern: String,
    store: inout [String],
    tokenPrefix: String
  ) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
      return xml
    }
    let ns = xml as NSString
    let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return xml }

    var result = xml
    // Replace from the end so earlier NSRange offsets stay valid.
    for match in matches.reversed() {
      let chunk = ns.substring(with: match.range)
      let index = store.count
      store.append(chunk)
      let placeholder = token(tokenPrefix, index: index)
      guard let range = Range(match.range, in: result) else { continue }
      result.replaceSubrange(range, with: placeholder)
    }
    return result
  }

  private static func unmaskSections(
    in xml: String,
    store: [String],
    tokenPrefix: String
  ) -> String {
    var result = xml
    for (index, chunk) in store.enumerated() {
      result = result.replacingOccurrences(of: token(tokenPrefix, index: index), with: chunk)
    }
    return result
  }

  private static func rewriteDateElements(
    in xml: String,
    tag: String,
    style: EmitStyle,
    didRewrite: inout Bool
  ) -> String {
    let pattern = "<(\(tag))\\b([^>]*)>([\\s\\S]*?)</\(tag)>"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return xml
    }
    let ns = xml as NSString
    let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return xml }

    var result = xml
    for match in matches.reversed() {
      guard match.numberOfRanges >= 4 else { continue }
      let openName = ns.substring(with: match.range(at: 1))
      let attrs = ns.substring(with: match.range(at: 2))
      let rawInner = ns.substring(with: match.range(at: 3))
      let trimmed = rawInner.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, let date = FeedDateParser.parse(trimmed) else { continue }
      let canonical = emit(date, style: style)
      let replacement = "<\(openName)\(attrs)>\(canonical)</\(openName)>"
      let original = ns.substring(with: match.range)
      guard replacement != original else { continue }
      guard let range = Range(match.range, in: result) else { continue }
      result.replaceSubrange(range, with: replacement)
      didRewrite = true
    }
    return result
  }

  private static func emit(_ date: Date, style: EmitStyle) -> String {
    switch style {
    case .rfc822:
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      // FeedKit RFC822DateFormatter accepts this form.
      formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
      return formatter.string(from: date)
    case .rfc3339:
      let iso = ISO8601DateFormatter()
      iso.formatOptions = [.withInternetDateTime]
      return iso.string(from: date)
    }
  }
}
