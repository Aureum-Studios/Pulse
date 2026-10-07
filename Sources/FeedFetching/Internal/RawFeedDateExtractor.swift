import Foundation

/// Pulls raw date strings from **JSON Feed** bytes so `FeedDateParser` can
/// recover values FeedKit discarded as `nil` `Date?`.
///
/// RSS/Atom recovery is handled by `FeedDateNormalizer` (pre-FeedKit rewrite),
/// not by scraping item blocks.
enum RawFeedDateExtractor {
  struct ItemDates {
    var published: String?
    var updated: String?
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
}
