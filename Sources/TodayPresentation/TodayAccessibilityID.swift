import TodayComposer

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
  /// The failed-refresh banner (PQ2), its message and its Try Again.
  public static let refreshFailed = "today.refreshFailed"
  public static let refreshFailedMessage = "today.refreshFailed.message"
  public static let refreshFailedTryAgain = "today.refreshFailed.tryAgain"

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
