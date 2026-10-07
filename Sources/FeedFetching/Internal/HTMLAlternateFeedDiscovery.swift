import Foundation

/// Discovers feed candidates from HTML `<link rel="alternate" …>` tags.
enum HTMLAlternateFeedDiscovery {
  /// Returns feed candidates found in `html`, with `href` resolved against `baseURL`.
  /// Candidates are deduplicated by `FeedURLNormalizer.normalize`.
  static func discover(html: String, baseURL: URL) -> [FeedCandidate] {
    var seenNormalized = Set<String>()
    var candidates: [FeedCandidate] = []

    for tagAttributes in linkTagAttributeBlocks(in: html) {
      let attrs = parseAttributes(tagAttributes)
      guard let rel = attrs["rel"], relTokens(rel).contains("alternate") else { continue }
      guard let hrefRaw = attrs["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !hrefRaw.isEmpty
      else { continue }

      let mimeType = attrs["type"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      guard isFeedCandidate(mimeType: mimeType, href: hrefRaw) else { continue }

      guard let resolved = URL(string: hrefRaw, relativeTo: baseURL)?.absoluteURL else { continue }
      let normalized = FeedURLNormalizer.normalize(resolved)
      guard seenNormalized.insert(normalized).inserted else { continue }

      let title = attrs["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      candidates.append(
        FeedCandidate(
          url: resolved,
          title: (title?.isEmpty == false) ? title : nil,
          mimeType: (mimeType?.isEmpty == false) ? mimeType : nil
        )
      )
    }

    return candidates
  }

  // MARK: - Feed MIME / path heuristics

  static func isFeedMIMEType(_ type: String) -> Bool {
    let media = normalizedMediaType(type)

    if media.contains("rss") || media.contains("atom") { return true }
    if media.contains("json") { return true }  // application/feed+json, application/json
    return false
  }

  /// `application/xml` / `text/xml` alone are ambiguous; accept only with path hints.
  static func isAmbiguousXMLType(_ type: String) -> Bool {
    let media = normalizedMediaType(type)
    return media == "application/xml" || media == "text/xml"
  }

  private static func normalizedMediaType(_ type: String) -> String {
    type
      .split(separator: ";", maxSplits: 1)
      .first
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      ?? type.lowercased()
  }

  static func hrefLooksLikeFeedPath(_ href: String) -> Bool {
    let path = (URL(string: href)?.path ?? href).lowercased()
    let feedPathHints = [
      "/feed", "/feeds", "/rss", "/atom", "/index.xml", "/feed.xml", "/rss.xml",
      "/atom.xml", ".rss", ".atom", ".xml", "jsonfeed", "feed.json", "rss.json",
    ]
    return feedPathHints.contains { path.contains($0) }
  }

  private static func isFeedCandidate(mimeType: String?, href: String) -> Bool {
    if let mimeType, !mimeType.isEmpty {
      if isFeedMIMEType(mimeType) {
        return true
      }
      if isAmbiguousXMLType(mimeType) {
        return hrefLooksLikeFeedPath(href)
      }
      return false
    }
    return hrefLooksLikeFeedPath(href)
  }

  // MARK: - HTML scanning

  private static func linkTagAttributeBlocks(in html: String) -> [String] {
    // Case-insensitive `<link …>` / `<link …/>` attribute interiors.
    let pattern = #"<link\b([^>]*)>"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return []
    }
    let ns = html as NSString
    let full = NSRange(location: 0, length: ns.length)
    return regex.matches(in: html, options: [], range: full).compactMap { match in
      guard match.numberOfRanges >= 2 else { return nil }
      let r = match.range(at: 1)
      guard r.location != NSNotFound else { return nil }
      return ns.substring(with: r)
    }
  }

  /// Parses `name="value"` / `name='value'` / `name=bare` attributes (order-independent).
  private static func parseAttributes(_ raw: String) -> [String: String] {
    var result: [String: String] = [:]
    let pattern = #"([A-Za-z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
      return result
    }
    let ns = raw as NSString
    let full = NSRange(location: 0, length: ns.length)
    for match in regex.matches(in: raw, options: [], range: full) {
      guard match.numberOfRanges >= 5 else { continue }
      let name = ns.substring(with: match.range(at: 1)).lowercased()
      let value: String
      if match.range(at: 2).location != NSNotFound {
        value = ns.substring(with: match.range(at: 2))
      } else if match.range(at: 3).location != NSNotFound {
        value = ns.substring(with: match.range(at: 3))
      } else if match.range(at: 4).location != NSNotFound {
        value = ns.substring(with: match.range(at: 4))
      } else {
        continue
      }
      result[name] = value
    }
    return result
  }

  private static func relTokens(_ rel: String) -> Set<String> {
    Set(
      rel
        .lowercased()
        .split(whereSeparator: { $0.isWhitespace })
        .map(String.init)
    )
  }
}

/// Heuristic: response body / content-type looks like HTML worth scanning for alternates.
enum HTMLBodyDetector {
  static func looksLikeHTML(data: Data, contentType: String?) -> Bool {
    if let contentType, contentType.lowercased().contains("html") {
      return true
    }
    // Decode a prefix for sniffing; feeds are usually UTF-8 / ASCII-compatible.
    let prefixLen = min(data.count, 4096)
    guard prefixLen > 0 else { return false }
    let prefix = String(decoding: data.prefix(prefixLen), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = prefix.lowercased()
    if lower.hasPrefix("<!doctype") || lower.hasPrefix("<html") {
      return true
    }
    // Loose: contains a link tag (discovery path still filters feed types).
    if lower.contains("<link") {
      return true
    }
    return false
  }
}
