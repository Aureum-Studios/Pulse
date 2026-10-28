#if DEBUG
  /// The launch arguments and release notification shared by the app's onboarding stub
  /// (`OnboardingStub`) and `PulseUITests`. Compiled into both targets (project.yml), because the
  /// UI test bundle doesn't link the app.
  enum OnboardingStubSignal {
    /// `-PulseOnboardingStub succeed|fail`: offline fakes for subscribe and OPML import.
    static let stubArgument = "-PulseOnboardingStub"
    /// Hold every stubbed load until `releaseNotification` is posted, instead of finishing it after
    /// `OnboardingStub.autoReleaseDelay`. The UI tests pass it; manual QA launches don't.
    static let holdArgument = "-PulseOnboardingStubHold"
    /// Darwin notification that releases held loads. By hand on a booted simulator:
    /// `xcrun simctl spawn booted notifyutil -p studios.aureum.pulse.uitest.onboardingStub.release`
    static let releaseNotification = "studios.aureum.pulse.uitest.onboardingStub.release"
  }
#endif
