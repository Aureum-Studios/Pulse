import Foundation

/// Pulls raw date strings from feed bytes so `FeedDateParser` can recover
/// values FeedKit discarded as `nil` `Date?`.
enum RawFeedDateExtractor {
  struct ItemDates {
    var published: String?
    var updated: String?
  }

  static func rssItemPubDates(from data: Data) -> [String?] {
    itemBlocks(in: data, tag: "item").map { block in
      firstCapture(in: block, tag: "pubDate")
    }
  }

  static func atomEntryDates(from data: Data) -> [ItemDates] {
    itemBlocks(in: data, tag: "entry").map { block in
      ItemDates(
        published: firstCapture(in: block, tag: "published"),
        updated: firstCapture(in: block, tag: "updated")
      )
    }
  }

  static func jsonItemDates(from data: Data) -> [ItemDates] {
    guard
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let items = root["items"] as? [[String: Any]]
    else { return [] }
    return items.map { item in
      ItemDates(
        published: item["date_published"] as? String,
        updated: item["date_modified"] as? String
      )
    }
  }

  // MARK: - XML helpers

  private static func itemBlocks(in data: Data, tag: String) -> [String] {
    guard let xml = decodeXMLString(data) else { return [] }
    let pattern = "<\(tag)\\b[^>]*>([\\s\\S]*?)</\(tag)>"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return []
    }
    let ns = xml as NSString
    let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
    return matches.compactMap { match in
      guard match.numberOfRanges > 1 else { return nil }
      return ns.substring(with: match.range(at: 1))
    }
  }

  private static func firstCapture(in block: String, tag: String) -> String? {
    let pattern = "<\(tag)\\b[^>]*>([\\s\\S]*?)</\(tag)>"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return nil
    }
    let ns = block as NSString
    guard let match = regex.firstMatch(in: block, range: NSRange(location: 0, length: ns.length)),
          match.numberOfRanges > 1
    else { return nil }
    let raw = ns.substring(with: match.range(at: 1))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return raw.isEmpty ? nil : raw
  }

  private static func decodeXMLString(_ data: Data) -> String? {
    if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
    return String(data: data, encoding: .isoLatin1)
  }
}
