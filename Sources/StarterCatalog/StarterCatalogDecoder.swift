import Foundation

/// Decodes the catalog JSON wire format. Shared by the bundled provider and any future remote one.
///
/// ```json
/// { "schemaVersion": 1,
///   "categories": [ { "id": "technology", "symbol": "cpu",
///                     "name": { "en": "Technology", "es": "Tecnología" },
///                     "feeds": [ { "title": "…", "feedURL": "https://…", "siteURL": "https://…",
///                                  "summary": { "en": "…" } } ] } ] }
/// ```
///
/// Validation: supported version, non-empty, unique category ids, every category has a name
/// with an `en` fallback and ≥1 feed, feed URLs are absolute http(s), no duplicate feed URL
/// within a category (the same feed may appear in several categories).
public enum StarterCatalogDecoder {
  public static let supportedSchemaVersion = 1

  public static func decode(_ data: Data) throws -> StarterCatalog {
    let wire: WireCatalog
    do {
      wire = try JSONDecoder().decode(WireCatalog.self, from: data)
    } catch {
      throw StarterCatalogError.malformed(String(describing: error))
    }
    guard wire.schemaVersion == supportedSchemaVersion else {
      throw StarterCatalogError.unsupportedSchemaVersion(wire.schemaVersion)
    }
    guard !wire.categories.isEmpty else { throw StarterCatalogError.empty }

    var seenCategories = Set<String>()
    let categories = try wire.categories.map { c -> StarterCategory in
      guard !c.id.isEmpty, seenCategories.insert(c.id).inserted else {
        throw StarterCatalogError.malformed("duplicate or empty category id '\(c.id)'")
      }
      guard c.name[LocalizedText.fallbackLanguage]?.isEmpty == false else {
        throw StarterCatalogError.malformed("category '\(c.id)' missing '\(LocalizedText.fallbackLanguage)' name")
      }
      guard !c.feeds.isEmpty else {
        throw StarterCatalogError.malformed("category '\(c.id)' has no feeds")
      }
      var seenFeeds = Set<String>()
      let feeds = try c.feeds.map { f -> StarterFeed in
        guard let url = httpURL(f.feedURL) else {
          throw StarterCatalogError.malformed("invalid feedURL '\(f.feedURL)' in '\(c.id)'")
        }
        guard seenFeeds.insert(url.absoluteString).inserted else {
          throw StarterCatalogError.malformed("duplicate feed '\(f.feedURL)' in '\(c.id)'")
        }
        return StarterFeed(
          feedURL: url,
          siteURL: f.siteURL.flatMap(httpURL),
          title: f.title,
          summary: f.summary.map(LocalizedText.init)
        )
      }
      return StarterCategory(id: c.id, name: LocalizedText(c.name), symbol: c.symbol, feeds: feeds)
    }
    return StarterCatalog(schemaVersion: wire.schemaVersion, categories: categories)
  }

  private static func httpURL(_ string: String) -> URL? {
    guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", url.host?.isEmpty == false
    else { return nil }
    return url
  }

  private struct WireCatalog: Decodable {
    var schemaVersion: Int
    var categories: [WireCategory]
  }

  private struct WireCategory: Decodable {
    var id: String
    var name: [String: String]
    var symbol: String?
    var feeds: [WireFeed]
  }

  private struct WireFeed: Decodable {
    var title: String
    var feedURL: String
    var siteURL: String?
    var summary: [String: String]?
  }
}
