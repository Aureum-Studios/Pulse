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
/// Validation (any failure throws `.malformed`, nothing is silently dropped):
/// - supported `schemaVersion`, at least one category;
/// - category ids non-blank (not whitespace-only) and unique;
/// - every name translation non-blank, and an `en` name present;
/// - ≥1 feed per category; feed titles non-blank;
/// - `feedURL` is an absolute **https** URL with a host;
/// - `siteURL`, when present, is an absolute http(s) URL with a host;
/// - no duplicate feed within a category by normalized identity (`StarterFeed.id`, same rules as
///   `FeedURLNormalizer`). The same feed may appear in several categories.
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
      guard !isBlank(c.id), seenCategories.insert(c.id).inserted else {
        throw StarterCatalogError.malformed("duplicate or blank category id '\(c.id)'")
      }
      try validate(c.name, what: "name of category '\(c.id)'")
      guard c.name[LocalizedText.fallbackLanguage] != nil else {
        throw StarterCatalogError.malformed("category '\(c.id)' missing '\(LocalizedText.fallbackLanguage)' name")
      }
      guard !c.feeds.isEmpty else {
        throw StarterCatalogError.malformed("category '\(c.id)' has no feeds")
      }
      var seenFeeds = Set<String>()
      let feeds = try c.feeds.map { f -> StarterFeed in
        guard !isBlank(f.title) else {
          throw StarterCatalogError.malformed("blank feed title in '\(c.id)'")
        }
        guard let url = absoluteURL(f.feedURL, schemes: ["https"]) else {
          throw StarterCatalogError.malformed("invalid or non-https feedURL '\(f.feedURL)' in '\(c.id)'")
        }
        var siteURL: URL?
        if let rawSite = f.siteURL {
          guard let site = absoluteURL(rawSite, schemes: ["http", "https"]) else {
            throw StarterCatalogError.malformed("invalid siteURL '\(rawSite)' in '\(c.id)'")
          }
          siteURL = site
        }
        if let summary = f.summary {
          try validate(summary, what: "summary of '\(f.feedURL)'")
        }
        let feed = StarterFeed(
          feedURL: url, siteURL: siteURL, title: f.title, summary: f.summary.map(LocalizedText.init))
        guard seenFeeds.insert(feed.id).inserted else {
          throw StarterCatalogError.malformed("duplicate feed '\(f.feedURL)' in '\(c.id)'")
        }
        return feed
      }
      return StarterCategory(id: c.id, name: LocalizedText(c.name), symbol: c.symbol, feeds: feeds)
    }
    return StarterCatalog(schemaVersion: wire.schemaVersion, categories: categories)
  }

  private static func isBlank(_ s: String) -> Bool {
    s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private static func validate(_ text: [String: String], what: String) throws {
    for (lang, value) in text where isBlank(lang) || isBlank(value) {
      throw StarterCatalogError.malformed("blank translation '\(lang)' in \(what)")
    }
  }

  private static func absoluteURL(_ string: String, schemes: Set<String>) -> URL? {
    guard string == string.trimmingCharacters(in: .whitespacesAndNewlines),
      let url = URL(string: string), let scheme = url.scheme?.lowercased(),
      schemes.contains(scheme), url.host?.isEmpty == false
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
