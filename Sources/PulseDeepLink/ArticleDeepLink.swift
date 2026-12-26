import Foundation

/// A link into one article in Pulse (AUR-56): what a Today widget card opens.
///
/// `studios.aureum.pulse://article?item=<Item.id>&feed=<Feed.normalizedURL>`, with both values
/// percent-encoded as query items, so any item id survives the round trip. The scheme is Pulse's
/// bundle ID (reverse DNS, so it can't collide with another app's). The widget builds the URL with
/// ``url``; the app parses it with ``init(url:)``. Both use this one type, so the format can't drift.
///
/// Parsing is strict: only this scheme and host, no path, user, password, port or fragment, exactly one
/// non-empty `item`. `feed` is optional (an empty one counts as absent) and other query items are
/// ignored, so a later widget can add fields without breaking an older app.
public struct ArticleDeepLink: Hashable, Sendable, Identifiable {
  public static let scheme = "studios.aureum.pulse"
  public static let articleHost = "article"
  static let itemKey = "item"
  static let feedKey = "feed"

  /// SyncStore `Item.id`.
  public var itemID: String
  /// SyncStore `Feed.normalizedURL`, when known. A hint only; the item id alone finds the article.
  public var feedID: String?

  public var id: String { itemID }

  public init(itemID: String, feedID: String? = nil) {
    self.itemID = itemID
    self.feedID = feedID
  }

  /// The URL a widget card links to.
  public var url: URL {
    var components = URLComponents()
    components.scheme = Self.scheme
    components.host = Self.articleHost
    var query = [URLQueryItem(name: Self.itemKey, value: itemID)]
    if let feedID, !feedID.isEmpty { query.append(URLQueryItem(name: Self.feedKey, value: feedID)) }
    // `URLQueryItem` leaves `+`, `&`-free reserved characters, etc. as they are; encode everything
    // outside the unreserved set so the value can't be misread by any parser.
    components.percentEncodedQuery = query.map { "\($0.name)=\(Self.encode($0.value ?? ""))" }
      .joined(separator: "&")
    guard let url = components.url else {
      // Unreachable: a fixed scheme and host with an encoded query always form a URL.
      preconditionFailure("ArticleDeepLink couldn't form a URL")
    }
    return url
  }

  /// The article `url` links to, or nil when it isn't a Pulse article link.
  public init?(url: URL) {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.scheme?.lowercased() == Self.scheme,
      components.host?.lowercased() == Self.articleHost,
      components.path.isEmpty, components.user == nil, components.password == nil, components.port == nil,
      components.fragment == nil
    else { return nil }
    let query = components.queryItems ?? []
    let items = query.filter { $0.name == Self.itemKey }
    guard items.count == 1, let itemID = items[0].value, !itemID.isEmpty else { return nil }
    let feeds = query.filter { $0.name == Self.feedKey }
    guard feeds.count <= 1 else { return nil }
    let feedID = feeds.first?.value.flatMap { $0.isEmpty ? nil : $0 }
    self.init(itemID: itemID, feedID: feedID)
  }

  private static let unreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  private static func encode(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
  }
}
