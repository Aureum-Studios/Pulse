import XCTest

/// First-run onboarding journey (AUR-70, Platform UI tests).
@MainActor
final class OnboardingJourneyTests: XCTestCase {
  // Identifiers mirror `OnboardingAccessibilityID` (the UI test bundle doesn't link the package).
  private enum ID {
    static let root = "onboarding.root"
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
  }

  private let timeout: TimeInterval = 10

  private func launch(resetFirstRun: Bool) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    if resetFirstRun { app.launchArguments += ["-PulseResetFirstRun"] }
    app.launch()
    return app
  }

  private func onboarding(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)[ID.root].firstMatch
  }

  private func home(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)[ID.home].firstMatch
  }

  // MARK: - Tracer: first launch shows onboarding, Skip dismisses it, relaunch stays dismissed

  func testFirstLaunchShowsWelcomeAndSkipDismissesForGood() {
    let app = launch(resetFirstRun: true)
    XCTAssertTrue(onboarding(app).waitForExistence(timeout: timeout))
    XCTAssertTrue(app.staticTexts["Welcome to Pulse"].exists)

    app.buttons[ID.skip].tap()

    XCTAssertTrue(home(app).waitForExistence(timeout: timeout))
    XCTAssertFalse(onboarding(app).exists)

    app.terminate()
    let relaunched = launch(resetFirstRun: false)
    XCTAssertTrue(home(relaunched).waitForExistence(timeout: timeout))
    XCTAssertFalse(onboarding(relaunched).exists)
  }
}
