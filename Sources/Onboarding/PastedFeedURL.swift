import Foundation
import WebLink

/// Validates the Paste URL entry before anything is requested (AUR-70).
///
/// Only `http`/`https` addresses with a host are accepted (`WebURLPolicy`, the app-wide web-link
/// rule), so `file:`, `data:`, `javascript:`, `ftp:` and friends never reach FeedFetching.
/// Cleanup mirrors OPML import (`OPMLFeedURL`): surrounding whitespace is trimmed, a bare host
/// (`example.com/feed`) gets `https://`, and `feed://` / `feed:https://` / `feeds://` are
/// rewritten. Addresses carrying a user name or password are rejected: the URL is stored and
/// synced as the feed's identity, and `https://good.example@evil.example` is a classic disguise.
///
/// Private and loopback hosts (`192.168.x.x`, `localhost`) are allowed on purpose: requests go
/// from the user's own device (there is no Pulse server to protect), and self-hosted feeds on a
/// home network are a real use case.
public enum PastedFeedURL {
  public enum Rejection: Error, Sendable, Equatable {
    case empty
    case malformed
    /// Lowercased scheme that isn't http/https.
    case unsupportedScheme(String)
    case credentials

    public var message: String {
      switch self {
      case .empty:
        NSLocalizedString("onboarding.pasteURL.error.empty", value: "Enter a site or feed address.", comment: "Paste URL: nothing entered")
      case .malformed:
        NSLocalizedString("onboarding.pasteURL.error.malformed", value: "That doesn’t look like a web address.", comment: "Paste URL: not an address")
      case .unsupportedScheme:
        NSLocalizedString("onboarding.pasteURL.error.unsupportedScheme", value: "Only http and https addresses are supported.", comment: "Paste URL: e.g. file: or ftp:")
      case .credentials:
        NSLocalizedString("onboarding.pasteURL.error.credentials", value: "Remove the user name and password from the address.", comment: "Paste URL: user:password@ in the address")
      }
    }
  }

  public static func parse(_ raw: String) -> Result<URL, Rejection> {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return .failure(.empty) }
    // Recent Foundation percent-encodes spaces in `URL(string:)`; an address never has them.
    guard !text.contains(where: { $0.isWhitespace }) else { return .failure(.malformed) }

    text = rewritingFeedSchemes(text)
    if let scheme = explicitScheme(of: text) {
      guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme(scheme)) }
    } else if looksLikeBareHost(text) {
      text = "https://" + text
    } else {
      return .failure(.malformed)
    }

    guard let url = URL(string: text), WebURLPolicy.isWebURL(url) else { return .failure(.malformed) }
    guard url.user == nil, url.password == nil else { return .failure(.credentials) }
    return .success(url)
  }

  // MARK: - Same rules as OPMLService's `OPMLFeedURL`

  /// `feed://x` → `http://x`, `feed:https://x` → `https://x`, `feeds://x` → `https://x`.
  private static func rewritingFeedSchemes(_ text: String) -> String {
    let lower = text.lowercased()
    if lower.hasPrefix("feed:http://") || lower.hasPrefix("feed:https://") {
      return String(text.dropFirst("feed:".count))
    }
    if lower.hasPrefix("feed://") { return "http://" + text.dropFirst("feed://".count) }
    if lower.hasPrefix("feeds://") { return "https://" + text.dropFirst("feeds://".count) }
    return text
  }

  /// Lowercased scheme if `text` has one; `example.com:8080/feed` is a host with a port.
  private static func explicitScheme(of text: String) -> String? {
    guard let colon = text.firstIndex(of: ":") else { return nil }
    let candidate = text[..<colon]
    guard let first = candidate.first, first.isASCII, first.isLetter,
      candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
    else { return nil }
    let rest = text[text.index(after: colon)...]
    if rest.hasPrefix("//") { return candidate.lowercased() }
    if let next = rest.first, next.isNumber { return nil }
    return candidate.lowercased()
  }

  private static let fileLikeSuffixes: Set<String> = [
    "xml", "rss", "rdf", "atom", "json", "php", "html", "htm", "cgi", "asp", "aspx", "jsp", "opml",
  ]

  /// `example.com/feed.xml`, `localhost:8080/rss` → true; `feed.xml`, `feeds/main` → false.
  private static func looksLikeBareHost(_ text: String) -> Bool {
    guard let first = text.first, first.isLetter || first.isNumber else { return false }
    let hostAndPort = text.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })
    let host = hostAndPort.split(separator: ":", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
    if host == "localhost" { return true }
    guard host.contains("."),
      host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
    else { return false }
    guard let tld = host.split(separator: ".").last, tld.count >= 2, tld.allSatisfy(\.isLetter) else {
      return false
    }
    return !fileLikeSuffixes.contains(String(tld))
  }
}
