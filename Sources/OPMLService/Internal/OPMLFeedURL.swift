import Foundation

/// Cleans up OPML `xmlUrl` values and produces the normalized feed identity.
enum OPMLFeedURL {
  typealias Failure = OPMLImportSummary.FailureReason

  /// Raw attribute → absolute http(s) URL (normalize with ``FeedURLIdentity``).
  /// - Parameter base: Used only for genuinely relative values (e.g. `/feed.xml`).
  static func resolve(_ raw: String, base: URL?) -> Result<URL, Failure> {
    var text = HTMLEntities.decode(raw)  // double-escaped `&amp;amp;` etc.
    text.removeAll(where: { $0 == "\n" || $0 == "\r" || $0 == "\t" })
    text = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}\u{00A0}")))
    guard !text.isEmpty else { return .failure(.missingURL) }

    text = percentEncodingUnsafeASCII(text)
    text = rewritingFeedSchemes(text)

    if let scheme = explicitScheme(of: text) {
      guard scheme == "http" || scheme == "https" else {
        return .failure(.unsupportedScheme(scheme))
      }
      return absoluteHTTPURL(text).map { .success($0) } ?? .failure(.invalidURL)
    }

    if looksLikeBareHost(text), let url = absoluteHTTPURL("https://" + text) {
      return .success(url)
    }
    if let base, let url = URL(string: text, relativeTo: base)?.absoluteURL,
       let checked = absoluteHTTPURL(url.absoluteString) {
      return .success(checked)
    }
    return .failure(.invalidURL)
  }

  /// Best-effort site URL (`htmlUrl`); relative values resolve against the feed URL.
  static func siteURL(fromRaw raw: String?, feedURL: URL) -> String? {
    guard let raw else { return nil }
    guard case .success(let url) = resolve(raw, base: feedURL),
          var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return nil }
    // Tidy scheme/host/default port but keep the path as given (site URLs aren't identities).
    components.scheme = components.scheme?.lowercased()
    components.host = components.host?.lowercased()
    if (components.scheme == "http" && components.port == 80) || (components.scheme == "https" && components.port == 443) {
      components.port = nil
    }
    return components.string ?? url.absoluteString
  }

  // MARK: - Steps

  private static func percentEncodingUnsafeASCII(_ text: String) -> String {
    var output = ""
    for character in text {
      switch character {
      case " ": output += "%20"
      case "\"": output += "%22"
      case "<": output += "%3C"
      case ">": output += "%3E"
      case "\\": output += "%5C"
      case "^": output += "%5E"
      case "`": output += "%60"
      case "{": output += "%7B"
      case "|": output += "%7C"
      case "}": output += "%7D"
      default: output.append(character)
      }
    }
    return output
  }

  /// `feed://x` → `http://x`, `feed:https://x` → `https://x`, `feeds://x` → `https://x`,
  /// `//x` → `https://x`.
  private static func rewritingFeedSchemes(_ text: String) -> String {
    let lower = text.lowercased()
    if lower.hasPrefix("feed:http://") || lower.hasPrefix("feed:https://") {
      return String(text.dropFirst("feed:".count))
    }
    if lower.hasPrefix("feed://") {
      return "http://" + text.dropFirst("feed://".count)
    }
    if lower.hasPrefix("feeds://") {
      return "https://" + text.dropFirst("feeds://".count)
    }
    if lower.hasPrefix("//") {
      return "https:" + text
    }
    return text
  }

  /// Lowercased scheme if `text` has one (`http://…`, `mailto:…`), else `nil`.
  /// `example.com:8080/feed` is treated as a bare host, not as scheme `example.com`.
  private static func explicitScheme(of text: String) -> String? {
    guard let colon = text.firstIndex(of: ":") else { return nil }
    let candidate = text[..<colon]
    guard let first = candidate.first, first.isASCII, first.isLetter,
          candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
    else { return nil }
    let rest = text[text.index(after: colon)...]
    if rest.hasPrefix("//") { return candidate.lowercased() }
    if let next = rest.first, next.isNumber { return nil }  // host:port
    return candidate.lowercased()
  }

  private static let fileLikeSuffixes: Set<String> = [
    "xml", "rss", "rdf", "atom", "json", "php", "html", "htm", "cgi", "asp", "aspx", "jsp", "opml",
  ]

  /// `example.com/feed.xml`, `www.example.co.uk`, `localhost:8080/rss` → true;
  /// `/feed.xml`, `feed.xml`, `feeds/main` → false.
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

  private static func absoluteHTTPURL(_ text: String) -> URL? {
    guard let components = URLComponents(string: text),
          let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
          let host = components.host, !host.isEmpty,
          let url = components.url
    else { return nil }
    return url
  }
}

/// Feed identity rules. Intentionally mirrors `FeedFetching.FeedURLNormalizer` so OPML imports and
/// pasted-URL subscribes dedupe to the same key; duplicated (not imported) to keep this target
/// Foundation-only and free of FeedKit. Keep the two in sync (see `OPMLFeedURLTests`).
enum FeedURLIdentity {
  /// Lowercases host/scheme, strips fragment, drops default ports, strips trailing slash
  /// (root path becomes empty so `https://example.com/` → `https://example.com`).
  static func normalize(_ url: URL) -> String {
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
