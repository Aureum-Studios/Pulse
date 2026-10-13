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

  /// Call immediately before `loadHTMLString(_:baseURL:)` with the same base URL.
  public mutating func willLoadDocument(baseURL: URL?) {
    pendingLoads.append(baseURL?.absoluteString ?? Self.blankURL)
  }

  public mutating func decide(isLinkActivated: Bool, isMainFrame: Bool, url: URL?) -> Decision {
    if isLinkActivated { return .handOff }
    let requested = url?.absoluteString ?? Self.blankURL
    guard isMainFrame, let index = pendingLoads.firstIndex(of: requested) else { return .cancel }
    pendingLoads.remove(at: index)
    return .allow
  }
}
