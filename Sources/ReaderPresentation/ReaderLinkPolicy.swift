import Foundation

/// Where a tapped link in article content should open.
public enum ReaderLinkPolicy {
  public enum Route: Sendable, Equatable {
    case inAppBrowser
    case external
    case ignore
  }

  public static func route(_ url: URL, preferInApp: Bool) -> Route {
    if ReaderWebLink.isWebURL(url) { return preferInApp ? .inAppBrowser : .external }
    return switch url.scheme?.lowercased() {
    case "mailto", "tel": .external
    default: .ignore
    }
  }
}
