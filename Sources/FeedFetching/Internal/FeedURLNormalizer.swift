import Foundation

/// Canonical feed-URL identity used for `NormalizedFeed.id` and duplicate detection.
public enum FeedURLNormalizer {
  /// Lowercases host/scheme, strips fragment, drops default ports, strips trailing slash
  /// (root path becomes empty so `https://example.com/` → `https://example.com`).
  public static func normalize(_ url: URL) -> String {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return url.absoluteString
    }

    components.fragment = nil

    if let host = components.host {
      components.host = host.lowercased()
    }
    if let scheme = components.scheme {
      components.scheme = scheme.lowercased()
    }

    if let port = components.port {
      let scheme = components.scheme?.lowercased()
      if (scheme == "http" && port == 80) || (scheme == "https" && port == 443) {
        components.port = nil
      }
    }

    var path = components.percentEncodedPath
    if !path.isEmpty {
      while path.count > 1, path.hasSuffix("/") {
        path.removeLast()
      }
      if path == "/" {
        path = ""
      }
      components.percentEncodedPath = path
    }

    return components.string ?? url.absoluteString
  }
}
