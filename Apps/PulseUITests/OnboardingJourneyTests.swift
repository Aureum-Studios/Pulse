import XCTest

/// First-run onboarding journey (AUR-70, Platform UI tests): welcome → each way in → progress →
/// finished / all failed → retry / skip.
///
/// Launch arguments (honoured by Debug builds only): `-PulseResetFirstRun` forgets a finished first
/// run; `-PulseOnboardingStub succeed|fail` swaps subscribe / OPML import for offline fakes (and
/// the system file picker for a canned file), so no test touches the network or the library.
///
/// No step depends on how fast the simulator is (AUR-82): a stubbed load holds until the test
/// releases it (`releaseStubbedLoads()`), so progress is a state to wait for, not a window to
/// catch; every tap waits for its target to be hittable, not merely to exist.
@MainActor
final class OnboardingJourneyTests: XCTestCase {
  // Identifiers mirror `OnboardingAccessibilityID` (the UI test bundle doesn't link the package).
  private enum ID {
    static let root = "onboarding.root"
    static let home = "pulse.home"
    static let progress = "onboarding.progress"
    static let allFailed = "onboarding.allFailed"
    static let retry = "onboarding.retry"
    static let allFailedSkip = "onboarding.allFailed.skip"
    static let loadingSkip = "onboarding.loading.skip"
    static let starter = "onboarding.choice.starter"
    static let opml = "onboarding.choice.importOPML"
    static let pasteURL = "onboarding.choice.pasteURL"
    static let skip = "onboarding.choice.skip"
    static let sheetCancel = "onboarding.sheet.cancel"
    static let starterConfirm = "onboarding.starter.confirm"
    static let pasteField = "onboarding.pasteURL.field"
    static let pasteAdd = "onboarding.pasteURL.add"
    static let pasteError = "onboarding.pasteURL.error"
    static func category(_ id: String) -> String { "onboarding.starter.category.\(id)" }
  }

  /// Mirrors `FirstRunComposition.StubLoadGate.releaseNotification`.
  private static let releaseStubNotification = "studios.aureum.pulse.uitest.onboardingStub.release"

  private enum Stub: String {
    case succeed
    case fail
  }

  private let timeout: TimeInterval = 15

  private func launch(resetFirstRun: Bool = true, stub: Stub? = nil) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    if resetFirstRun { app.launchArguments += ["-PulseResetFirstRun"] }
    if let stub { app.launchArguments += ["-PulseOnboardingStub", stub.rawValue] }
    app.launch()
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// Waits for `element` to exist; attaches the hierarchy and fails with `message` if it doesn't.
  @discardableResult
  private func waitFor(
    _ app: XCUIApplication, _ element: XCUIElement, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
  ) -> XCUIElement {
    if !element.waitForExistence(timeout: timeout) {
      attachHierarchy(app)
      XCTFail(message, file: file, line: line)
    }
    return element
  }

  /// Waits until `predicate` (an `NSPredicate` format over the element, e.g. `isEnabled == true`)
  /// holds. State an earlier tap or keystroke changes lands when the app gets the CPU, so
  /// assert it by waiting, never by reading it once.
  private func waitUntil(
    _ app: XCUIApplication, _ element: XCUIElement, _ predicate: String, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
    if XCTWaiter.wait(for: [expectation], timeout: timeout) != .completed {
      attachHierarchy(app)
      XCTFail(message, file: file, line: line)
    }
  }

  private func waitUntilEnabled(
    _ app: XCUIApplication, _ element: XCUIElement, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    waitUntil(app, element, "isEnabled == true", message, file: file, line: line)
  }

  /// Waits for `element` to go away (a dismissed step can still be in the tree mid-transition).
  private func waitUntilGone(
    _ app: XCUIApplication, _ element: XCUIElement, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    waitUntil(app, element, "exists == false", message, file: file, line: line)
  }

  /// Taps `element` once it is enabled and hittable: on screen and settled, not mid-presentation
  /// (a sheet still sliding in, a step swapping views). Existing alone isn't enough under load: a
  /// tap synthesized at a stale frame, or on a button its selection hasn't enabled yet, does
  /// nothing and the flow never moves on.
  private func tap(
    _ app: XCUIApplication, _ element: XCUIElement, _ name: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    waitFor(app, element, "\(name) missing", file: file, line: line)
    waitUntil(app, element, "isEnabled == true AND isHittable == true", "\(name) not enabled and hittable",
              file: file, line: line)
    element.tap()
  }

  /// Lets every stubbed load (held and future) finish; see `FirstRunComposition.StubLoadGate`.
  private func releaseStubbedLoads() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(Self.releaseStubNotification as CFString), nil, nil, true)
  }

  private func assertWelcome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    waitFor(app, element(app, ID.root), "onboarding not shown", file: file, line: line)
    waitFor(app, app.staticTexts["Welcome to Pulse"], "welcome title missing", file: file, line: line)
    for id in [ID.starter, ID.opml, ID.pasteURL, ID.skip] {
      waitFor(app, app.buttons[id], "\(id) missing", file: file, line: line)
    }
  }

  /// Progress shows (the stubbed load is held), then once released onboarding finishes and hands
  /// over to the app.
  private func assertProgressThenHome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    waitFor(app, element(app, ID.progress), "no progress", file: file, line: line)
    releaseStubbedLoads()
    waitFor(app, element(app, ID.home), "app not shown", file: file, line: line)
    waitUntilGone(app, element(app, ID.root), "onboarding still shown", file: file, line: line)
  }

  /// Opens the starter picker and selects Technology once the catalog has loaded.
  private func pickTechnology(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    tap(app, app.buttons[ID.starter], "starter", file: file, line: line)
    tap(app, element(app, ID.category("technology")), "technology row", file: file, line: line)
  }

  private func attachHierarchy(_ app: XCUIApplication) {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.lifetime = .keepAlways
    add(screenshot)
  }

  // MARK: - Skip; first run is remembered

  func testFirstLaunchShowsWelcomeAndSkipDismissesForGood() {
    let app = launch()
    assertWelcome(app)
    tap(app, app.buttons[ID.skip], "skip")
    waitFor(app, element(app, ID.home), "app not shown")
    waitUntilGone(app, element(app, ID.root), "onboarding still shown")

    app.terminate()
    let relaunched = launch(resetFirstRun: false)
    waitFor(relaunched, element(relaunched, ID.home), "app not shown after relaunch")
    waitUntilGone(relaunched, element(relaunched, ID.root), "onboarding shown after relaunch")
  }

  // MARK: - Skip while loading (r1): a slow load never traps first run

  func testSkipWhileLoadingGoesStraightToTheApp() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    pickTechnology(app)
    tap(app, app.buttons[ID.starterConfirm], "Add feeds")

    // The stubbed load is never released: it is still loading when Skip is tapped.
    tap(app, app.buttons[ID.loadingSkip], "Skip while loading")
    waitFor(app, element(app, ID.home), "app not shown")
    waitUntilGone(app, element(app, ID.root), "onboarding still shown")
  }

  // MARK: - Starter topics

  func testStarterTopicsPickCategoryThenProgressThenFinished() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    tap(app, app.buttons[ID.starter], "starter")

    let confirm = waitFor(app, app.buttons[ID.starterConfirm], "Add feeds missing")
    XCTAssertFalse(confirm.isEnabled, "nothing picked yet")
    tap(app, element(app, ID.category("technology")), "technology row")
    waitUntilEnabled(app, confirm, "Add feeds not enabled after picking a category")
    tap(app, confirm, "Add feeds")

    assertProgressThenHome(app)
  }

  func testStarterPickerCancelReturnsToWelcome() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    tap(app, app.buttons[ID.starter], "starter")
    tap(app, app.buttons[ID.sheetCancel], "Cancel")
    assertWelcome(app)
  }

  // MARK: - Import OPML

  func testImportOPMLShowsProgressThenFinished() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    tap(app, app.buttons[ID.opml], "Import OPML")
    assertProgressThenHome(app)
  }

  // MARK: - Paste URL

  func testPasteURLRejectsNonWebAddressThenSubscribesValidOne() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    tap(app, app.buttons[ID.pasteURL], "Paste URL")

    let field = element(app, ID.pasteField)
    tap(app, field, "URL field")
    field.typeText("file:///etc/passwd")
    tap(app, app.buttons[ID.pasteAdd], "Add")
    waitFor(app, element(app, ID.pasteError), "no rejection message")
    waitFor(app, app.staticTexts["Only http and https addresses are supported."], "rejection text missing")
    XCTAssertFalse(element(app, ID.progress).exists, "a rejected address must not start a load")

    let rejected = "file:///etc/passwd"
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: rejected.count))
    field.typeText("example.com/feed.xml")
    waitUntil(app, field, "value == 'example.com/feed.xml'", "field not replaced")
    tap(app, app.buttons[ID.pasteAdd], "Add")

    assertProgressThenHome(app)
  }

  // MARK: - All failed → retry / skip

  func testAllFailedOffersRetryBackToWelcomeAndSkip() {
    let app = launch(stub: .fail)
    assertWelcome(app)
    tap(app, app.buttons[ID.opml], "Import OPML")

    waitFor(app, element(app, ID.progress), "no progress")
    releaseStubbedLoads()  // from here on every stubbed load fails at once
    waitFor(app, element(app, ID.allFailed), "all-failed not shown")
    waitFor(app, app.staticTexts["Couldn’t load any feeds"], "all-failed text missing")

    tap(app, app.buttons[ID.retry], "Try again")
    assertWelcome(app)

    pickTechnology(app)
    tap(app, app.buttons[ID.starterConfirm], "Add feeds")
    waitFor(app, element(app, ID.allFailed), "all-failed not shown after retry")

    tap(app, app.buttons[ID.allFailedSkip], "Skip")
    waitFor(app, element(app, ID.home), "app not shown")
    waitUntilGone(app, element(app, ID.root), "onboarding still shown")
  }
}
