import Foundation
import WebLink

/// The reader's name for the app-wide web-link rule (``WebURLPolicy/isWebURL(_:)`` in `WebLink`): an
/// http or https URL (any case) with a non-empty host. Shared by Open Original, tapped-link routing
/// (``ReaderLinkPolicy``) and the sanitizer's URL check, so a link one of them treats as web is web
/// for all of them, and for Today. `SFSafariViewController` also only accepts http(s) URLs.
public enum ReaderWebLink {
  public static func isWebURL(_ url: URL) -> Bool { WebURLPolicy.isWebURL(url) }
}
