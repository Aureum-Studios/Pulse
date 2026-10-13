/// Decides navigations in the reader web view. Only a document load the view itself started is
/// allowed (tracked explicitly, so it works for a nil base URL / `about:blank`); tapped links
/// are handed off; everything else is cancelled.
public struct ReaderNavigationGate: Sendable, Equatable {
  public enum Decision: Sendable, Equatable {
    case allow
    case cancel
    case handOff
  }

  private var pendingLoads = 0

  public init() {}

  /// Call immediately before `loadHTMLString`.
  public mutating func willLoadDocument() { pendingLoads += 1 }

  public mutating func decide(isLinkActivated: Bool, isMainFrame: Bool) -> Decision {
    if isLinkActivated { return .handOff }
    guard isMainFrame, pendingLoads > 0 else { return .cancel }
    pendingLoads -= 1
    return .allow
  }
}
