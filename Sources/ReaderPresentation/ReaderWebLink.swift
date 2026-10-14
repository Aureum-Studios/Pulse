import Foundation

/// The single reader rule for "a web link": an http or https URL (any case) with a non-empty host.
/// Shared by Open Original, tapped-link routing (``ReaderLinkPolicy``) and the sanitizer's URL check,
/// so a link one of them treats as web is web for all of them. `SFSafariViewController` also only
/// accepts http(s) URLs.
public enum ReaderWebLink {
  public static func isWebURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty
    else { return false }
    return true
  }
}
