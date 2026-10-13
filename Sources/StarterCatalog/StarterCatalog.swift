import Foundation

/// Curated onboarding pack: categories → feed URLs + display metadata.
///
/// Source-agnostic value type. Today it comes from the bundled `starter-catalog.json`
/// (`BundledStarterCatalogProvider`); a future remote JSON source only needs to conform to
/// `StarterCatalogProviding` and can reuse `StarterCatalogDecoder` (same wire format).
public struct StarterCatalog: Equatable, Sendable {
  /// Wire-format version. Decoders reject versions they don't understand.
  public var schemaVersion: Int
  public var categories: [StarterCategory]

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
  public var id: String
  /// Localized display name; resolve with `name.resolved(for:)`.
  public var name: LocalizedText
  /// SF Symbol name for the category tile.
  public var symbol: String?
  public var feeds: [StarterFeed]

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
  /// Feed URL string; also the identity used to de-duplicate across categories.
  public var id: String { feedURL.absoluteString }
  public var feedURL: URL
  public var siteURL: URL?
  /// Publisher name (proper noun, not localized).
  public var title: String
  /// Optional localized one-line description for previews.
  public var summary: LocalizedText?

  public init(feedURL: URL, siteURL: URL? = nil, title: String, summary: LocalizedText? = nil) {
    self.feedURL = feedURL
    self.siteURL = siteURL
    self.title = title
    self.summary = summary
  }
}
