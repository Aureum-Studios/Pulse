import Foundation

public enum ReaderPlatform: Sendable, CaseIterable {
  case iOS, iPadOS, macOS
}

/// Where Open Original sends the item link.
public enum OpenOriginalDestination: Sendable, Equatable {
  /// iOS / iPadOS: in-app `SFSafariViewController`.
  case safariViewController(URL)
  /// macOS: the user's default browser.
  case defaultBrowser(URL)

  public var url: URL {
    switch self {
    case .safariViewController(let url), .defaultBrowser(let url): url
    }
  }
}

public enum OpenOriginal {
  /// Always the item's own link, unchanged; `nil` when there is no absolute http(s) link
  /// (`SFSafariViewController` only accepts http/https).
  public static func destination(for link: URL?, on platform: ReaderPlatform) -> OpenOriginalDestination? {
    guard let url = webURL(link) else { return nil }
    switch platform {
    case .iOS, .iPadOS: return .safariViewController(url)
    case .macOS: return .defaultBrowser(url)
    }
  }

  static func webURL(_ link: URL?) -> URL? {
    guard let link, ReaderWebLink.isWebURL(link) else { return nil }
    // Lowercase only the scheme (`HtTpS:` → `https:`); host, path and query are passed through.
    guard let scheme = link.scheme, scheme != scheme.lowercased(),
      var components = URLComponents(url: link, resolvingAgainstBaseURL: false)
    else { return link }
    components.scheme = scheme.lowercased()
    return components.url ?? link
  }
}
