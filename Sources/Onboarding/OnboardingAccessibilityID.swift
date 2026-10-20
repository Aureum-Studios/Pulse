/// Accessibility identifiers for the first-run UI, shared with the UI journey tests (AUR-70).
/// Identifiers only (never spoken), so they aren't localized.
public enum OnboardingAccessibilityID {
  public static let root = "onboarding.root"
  public static let progress = "onboarding.progress"
  public static let allFailed = "onboarding.allFailed"
  public static let retry = "onboarding.retry"
  public static let allFailedSkip = "onboarding.allFailed.skip"
  public static let loadingSkip = "onboarding.loading.skip"
  /// Launch spinner while the first-run decision is pending.
  public static let deciding = "onboarding.deciding"

  public static func choice(_ choice: OnboardingChoice) -> String {
    "onboarding.choice.\(choice.rawValue)"
  }
}

extension OnboardingAccessibilityID {
  public static let sheetCancel = "onboarding.sheet.cancel"
  public static let starterConfirm = "onboarding.starter.confirm"
  public static let pasteField = "onboarding.pasteURL.field"
  public static let pasteAdd = "onboarding.pasteURL.add"
  public static let pasteError = "onboarding.pasteURL.error"

  public static func starterCategory(_ id: String) -> String {
    "onboarding.starter.category.\(id)"
  }
}
