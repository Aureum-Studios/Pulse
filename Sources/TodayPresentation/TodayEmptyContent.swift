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

/// The adaptive card grid (AUR-48). The hero always spans the full width.
public enum TodayGridMetrics {
  public static func columns(forWidth width: Double) -> Int {
    switch width {
    case ..<600: 1
    case ..<1000: 2
    default: 3
    }
  }
}

/// Accessibility identifiers for UI tests (`Apps/PulseUITests/TodayJourneyTests` mirrors them).
public enum TodayAccessibilityID {
  /// The Today screen; the shell's first screen after onboarding (OnboardingJourneyTests, AppShellSmokeTests).
  public static let screen = "pulse.home"
  public static let loading = "today.loading"
  public static let refreshHint = "today.refreshHint"
  public static let addFeeds = "today.empty.addFeeds"
  public static let hero = "today.hero"
  public static let newStories = "today.newStories"
  public static let failed = "today.failed"
  public static let tryAgain = "today.failed.tryAgain"
  public static let refresh = "today.refresh"

  public static func empty(_ kind: TodayEmptyState) -> String {
    switch kind {
    case .noFeeds: "today.empty.noFeeds"
    case .noItems: "today.empty.noItems"
    case .allCaughtUp: "today.empty.allCaughtUp"
    }
  }

  public static func section(_ id: String) -> String { "today.section.\(id)" }
  public static func card(_ itemID: String) -> String { "today.card.\(itemID)" }
}
