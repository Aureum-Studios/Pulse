import Foundation

/// Copy for the starter picker and Paste URL sheet (AUR-70). Same `Bundle.main` lookup as the
/// rest of `OnboardingCopy`, so the app's string catalog owns translations.
extension OnboardingCopy {
  public static var cancelTitle: String {
    NSLocalizedString("onboarding.cancel", value: "Cancel", comment: "Close a first-run sheet without choosing")
  }

  public static var starterTitle: String {
    NSLocalizedString("onboarding.starter.title", value: "Starter topics", comment: "Starter picker title")
  }

  public static var starterConfirmTitle: String {
    NSLocalizedString("onboarding.starter.confirm", value: "Add feeds", comment: "Subscribe to the picked starter feeds")
  }

  public static var starterLoadFailed: String {
    NSLocalizedString("onboarding.starter.loadFailed", value: "Couldn’t load starter topics.", comment: "Starter catalog failed to load")
  }

  public static var pasteURLPlaceholder: String {
    NSLocalizedString("onboarding.pasteURL.placeholder", value: "Site or feed address", comment: "Paste URL field placeholder")
  }

  public static var pasteURLAddTitle: String {
    NSLocalizedString("onboarding.pasteURL.add", value: "Add", comment: "Subscribe to the pasted address")
  }
}
