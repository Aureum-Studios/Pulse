import Foundation

/// Decides what a single `<outline>` means. Pure, so the rules can be tested from a table.
enum OutlineClassifier {
  enum Kind: Equatable, Sendable {
    /// A subscription; `rawURL` is the attribute value before cleanup.
    case feed(rawURL: String)
    /// Clearly meant as a feed (feed `type`, `htmlUrl`, or an empty `xmlUrl`) but has no URL.
    /// Reported as a `.missingURL` failure, never turned into a folder.
    case feedMissingURL
    /// A non-subscription outline such as `type="link"` / `type="include"` with a `url`.
    case notAFeed
    /// A folder; a `nil` name is transparent (children keep the enclosing folders).
    case folder(name: String?)
    /// Nothing to import (nameless, URL-less, childless).
    case ignored
  }

  /// `type` values that mark a subscription.
  static let feedTypes: Set<String> = ["rss", "atom", "feed", "rdf", "json", "jsonfeed"]
  /// `type` values that mark a non-subscription outline.
  static let nonFeedTypes: Set<String> = ["link", "include", "html", "text", "song", "image"]

  static func classify(_ outline: OPMLOutline) -> Kind {
    let type = outline.type?.collapsingWhitespace.lowercased()
    let isFeedType = type.map(feedTypes.contains) ?? false
    let isNonFeedType = type.map(nonFeedTypes.contains) ?? false
    let hasChildren = !outline.children.isEmpty

    if let xmlURL = outline.xmlURL {
      if !isBlank(xmlURL) { return .feed(rawURL: xmlURL) }
      // Some exporters put xmlUrl="" on folders; a childless one is a broken feed.
      return hasChildren ? .folder(name: name(of: outline)) : .feedMissingURL
    }

    if let url = outline.url, !isBlank(url) {
      if isNonFeedType { return .notAFeed }
      if !hasChildren || isFeedType { return .feed(rawURL: url) }
      return .folder(name: name(of: outline))
    }

    if !hasChildren {
      if isNonFeedType { return .ignored }
      if isFeedType || !isBlank(outline.htmlURL) { return .feedMissingURL }
      return name(of: outline).map { .folder(name: $0) } ?? .ignored
    }

    return .folder(name: name(of: outline))
  }

  /// Display name from `text`, falling back to `title`.
  static func name(of outline: OPMLOutline) -> String? {
    cleanName(outline.text) ?? cleanName(outline.title)
  }

  /// Entity-decodes (double-escaped titles are common), collapses whitespace, empty → nil.
  static func cleanName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let cleaned = HTMLEntities.decode(raw).collapsingWhitespace
    return cleaned.isEmpty ? nil : cleaned
  }

  private static func isBlank(_ value: String?) -> Bool {
    value?.collapsingWhitespace.isEmpty ?? true
  }
}
