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
    guard let link, let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = link.host, !host.isEmpty
    else { return nil }
    return link
  }
}
