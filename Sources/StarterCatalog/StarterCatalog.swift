import Foundation

/// Curated onboarding pack: categories → feed URLs + display metadata.
///
/// Source-agnostic value type. Today it comes from the bundled `starter-catalog.json`
/// (`BundledStarterCatalogProvider`); a future remote JSON source only needs to conform to
/// `StarterCatalogProviding` and can reuse `StarterCatalogDecoder` (same wire format).
public struct StarterCatalog: Equatable, Sendable {
  /// Wire-format version. Decoders reject versions they don't understand.
  public let schemaVersion: Int
  public let categories: [StarterCategory]

  public init(schemaVersion: Int = StarterCatalogDecoder.supportedSchemaVersion, categories: [StarterCategory]) {
    self.schemaVersion = schemaVersion
    self.categories = categories
  }

  public func category(id: StarterCategory.ID) -> StarterCategory? {
    categories.first { $0.id == id }
  }
}

public struct StarterCategory: Identifiable, Equatable, Sendable {
  /// Stable, non-localized identifier (e.g. `"technology"`).
  public let id: String
  /// Localized display name; resolve with `name.resolved(for:)`.
  public let name: LocalizedText
  /// SF Symbol name for the category tile.
  public let symbol: String?
  public let feeds: [StarterFeed]

  public init(id: String, name: LocalizedText, symbol: String? = nil, feeds: [StarterFeed]) {
    self.id = id
    self.name = name
    self.symbol = symbol
    self.feeds = feeds
  }

  /// Display name in the given locale (default: current), with fallback.
  public func displayName(locale: Locale = .current) -> String {
    name.resolved(for: locale)
  }
}

public struct StarterFeed: Identifiable, Hashable, Sendable {
  /// Normalized feed URL: the same identity rules as `FeedFetching.FeedURLNormalizer`
  /// (lowercased scheme/host, no fragment, no default port, no trailing slash), so
  /// `https://Example.com/feed/` and `https://example.com/feed` are the same feed.
  public let id: String
  public let feedURL: URL
  public let siteURL: URL?
  /// Publisher name (proper noun, not localized).
  public let title: String
  /// Optional localized one-line description for previews.
  public let summary: LocalizedText?

  public init(feedURL: URL, siteURL: URL? = nil, title: String, summary: LocalizedText? = nil) {
    self.id = StarterFeedIdentity.normalize(feedURL)
    self.feedURL = feedURL
    self.siteURL = siteURL
    self.title = title
    self.summary = summary
  }
}
