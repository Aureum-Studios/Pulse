import Foundation

/// The single app-wide rule for "a web link": an `http` or `https` URL (scheme in any case) with a
/// non-empty host. Use it wherever a URL will be loaded or shown as web content (Today hero images,
/// Open Original, reader link routing, catalog/OPML site links) so they all agree.
public enum WebURLPolicy {
  public static func isWebURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty
    else { return false }
    return true
  }

  /// Parses `raw` (surrounding whitespace/newlines trimmed) and returns it only if it is a web URL.
  public static func webURL(from raw: String?) -> URL? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
      let url = URL(string: trimmed), isWebURL(url)
    else { return nil }
    return url
  }
}
