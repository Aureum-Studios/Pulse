import TodayComposer

/// One of Today's empty states (AUR-48): what it says, what it offers, and the refresh hint.
public struct TodayEmptyContent: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    /// The ways to add feeds (starter picks, a URL, OPML).
    case addFeeds
  }

  public var kind: TodayEmptyState
  public var title: String
  public var message: String
  public var actions: [Action]
  /// Every empty state suggests refreshing: a feed added after Skip may wait for the next refresh.
  public var refreshHint: String

  public init(_ kind: TodayEmptyState) {
    self.kind = kind
    title = TodayCopy.emptyTitle(kind)
    message = TodayCopy.emptyMessage(kind)
    switch kind {
    case .noFeeds, .noItems: actions = [.addFeeds]
    case .allCaughtUp: actions = []
    }
    refreshHint = TodayCopy.refreshHint
  }
}
