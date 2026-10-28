import Foundation

/// The UI test side of the app's onboarding stub (`OnboardingStub`, Debug builds).
enum OnboardingStubControl {
  enum Outcome: String {
    case succeed
    case fail
  }

  /// Offline loads that finish with `outcome`, held until `releaseLoads()`.
  static func launchArguments(_ outcome: Outcome) -> [String] {
    [OnboardingStubSignal.stubArgument, outcome.rawValue, OnboardingStubSignal.holdArgument]
  }

  /// Lets every held stubbed load (and every later one in that launch) finish.
  static func releaseLoads() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(OnboardingStubSignal.releaseNotification as CFString), nil, nil, true)
  }
}
