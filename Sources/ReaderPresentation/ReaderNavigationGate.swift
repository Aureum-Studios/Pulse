import Foundation

/// Decides navigations in the reader web view. Only a document load the view itself started is
/// allowed, and only for the URL that load is expected to commit (`baseURL`, or `about:blank`
/// when it is nil); tapped links are handed off; everything else is cancelled.
public struct ReaderNavigationGate: Sendable, Equatable {
  public enum Decision: Sendable, Equatable {
    case allow
    case cancel
    case handOff
  }

  static let blankURL = "about:blank"

  /// Expected URLs of loads started but not yet allowed, oldest first.
  private var pendingLoads: [String] = []

  public init() {}

  /// The form WebKit reports for a main-frame load of `url` (WHATWG-style): lowercased scheme and
  /// host, default port removed, empty path → `/`, dot segments resolved. Use the result both for
  /// `loadHTMLString(_:baseURL:)` and the gate. Other URLs (no host, `file:`) are returned as is.
  public static func canonical(_ url: URL?) -> URL? {
    guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
    guard let scheme = components.scheme?.lowercased(), let host = components.host, !host.isEmpty else { return url }
    components.scheme = scheme
    components.host = host.lowercased()
    if (scheme == "http" && components.port == 80) || (scheme == "https" && components.port == 443) {
      components.port = nil
    }
    let path = components.percentEncodedPath
    components.percentEncodedPath = path.isEmpty ? "/" : removingDotSegments(path)
    return components.url ?? url
  }

  /// RFC 3986 §5.2.4 for an absolute path.
  static func removingDotSegments(_ path: String) -> String {
    var output: [Substring] = []
    let segments = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
    for (index, segment) in segments.enumerated() {
      let isLast = index == segments.count - 1
      switch segment {
      case ".": if isLast { output.append("") }
      case "..":
        if !output.isEmpty { output.removeLast() }
        if isLast { output.append("") }
      default: output.append(segment)
      }
    }
    return "/" + output.joined(separator: "/")
  }

  /// Call immediately before `loadHTMLString(_:baseURL:)` with the same base URL.
  public mutating func willLoadDocument(baseURL: URL?) {
    pendingLoads.append(Self.canonical(baseURL)?.absoluteString ?? Self.blankURL)
  }

  public mutating func decide(isLinkActivated: Bool, isMainFrame: Bool, url: URL?) -> Decision {
    if isLinkActivated { return .handOff }
    let requested = Self.canonical(url)?.absoluteString ?? Self.blankURL
    guard isMainFrame, let index = pendingLoads.firstIndex(of: requested) else { return .cancel }
    pendingLoads.remove(at: index)
    return .allow
  }
}
