/// Accessibility identifiers for the first-run UI, shared with the UI journey tests (AUR-70).
/// Identifiers only (never spoken), so they aren't localized.
public enum OnboardingAccessibilityID {
  public static let root = "onboarding.root"
  public static let progress = "onboarding.progress"
  public static let allFailed = "onboarding.allFailed"
  public static let retry = "onboarding.retry"
  public static let allFailedSkip = "onboarding.allFailed.skip"

  public static func choice(_ choice: OnboardingChoice) -> String {
    "onboarding.choice.\(choice.rawValue)"
  }
}
