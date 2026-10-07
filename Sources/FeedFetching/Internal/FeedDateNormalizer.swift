import Foundation

/// Rewrites recoverable feed date *element* text into FeedKit-parseable forms
/// **before** `FeedParser(data:)`, so FeedKit itself populates `Date?`.
///
/// CDATA and comments are masked first so nested `<item>` / `<pubDate>`
/// inside description/content never become rewrite targets — unlike the old
/// index-zip scrape over non-greedy item blocks.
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

    xml = rewriteDateElements(in: xml, tag: "pubDate", style: .rfc822)
    xml = rewriteDateElements(in: xml, tag: "published", style: .rfc3339)
    xml = rewriteDateElements(in: xml, tag: "updated", style: .rfc3339)

    xml = unmaskSections(in: xml, store: commentStore, tokenPrefix: "FEEDDATE_COMMENT")
    xml = unmaskSections(in: xml, store: cdataStore, tokenPrefix: "FEEDDATE_CDATA")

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
    style: EmitStyle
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
      guard let range = Range(match.range, in: result) else { continue }
      result.replaceSubrange(range, with: replacement)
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
