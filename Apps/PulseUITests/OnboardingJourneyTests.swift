import XCTest

/// First-run onboarding journey (AUR-70, Platform UI tests): welcome → each way in → progress →
/// finished / all failed → retry / skip.
///
/// Launch arguments (honoured by Debug builds only): `-PulseResetFirstRun` forgets a finished first
/// run; `-PulseOnboardingStub succeed|fail` swaps subscribe / OPML import for offline fakes (and
/// the system file picker for a canned file), so no test touches the network or the library.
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

  private enum Stub: String {
    case succeed
    case fail
  }

  private let timeout: TimeInterval = 15

  private func launch(resetFirstRun: Bool = true, stub: Stub? = nil) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    // AUR-56: isolate every UI-test launch from the real app-group widget snapshot, including
    // relaunches with `resetFirstRun: false` (which omit `-PulseResetFirstRun`).
    app.launchArguments += ["-PulseUITest"]
    if resetFirstRun { app.launchArguments += ["-PulseResetFirstRun"] }
    if let stub { app.launchArguments += ["-PulseOnboardingStub", stub.rawValue] }
    app.launch()
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func assertWelcome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(element(app, ID.root).waitForExistence(timeout: timeout), "onboarding not shown", file: file, line: line)
    XCTAssertTrue(app.staticTexts["Welcome to Pulse"].exists, file: file, line: line)
    for id in [ID.starter, ID.opml, ID.pasteURL, ID.skip] {
      XCTAssertTrue(app.buttons[id].waitForExistence(timeout: timeout), "\(id) missing", file: file, line: line)
    }
  }

  /// Progress shows, then onboarding finishes and hands over to the app.
  private func assertProgressThenHome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    if !element(app, ID.progress).waitForExistence(timeout: timeout) {
      attachHierarchy(app)
      XCTFail("no progress", file: file, line: line)
    }
    XCTAssertTrue(element(app, ID.home).waitForExistence(timeout: timeout), "app not shown", file: file, line: line)
    XCTAssertFalse(element(app, ID.root).exists, "onboarding still shown", file: file, line: line)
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
    app.buttons[ID.skip].tap()
    XCTAssertTrue(element(app, ID.home).waitForExistence(timeout: timeout))
    XCTAssertFalse(element(app, ID.root).exists)

    app.terminate()
    let relaunched = launch(resetFirstRun: false)
    XCTAssertTrue(element(relaunched, ID.home).waitForExistence(timeout: timeout))
    XCTAssertFalse(element(relaunched, ID.root).exists)
  }

  // MARK: - Skip while loading (r1): a slow load never traps first run

  func testSkipWhileLoadingGoesStraightToTheApp() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    app.buttons[ID.starter].tap()
    let technology = element(app, ID.category("technology"))
    XCTAssertTrue(technology.waitForExistence(timeout: timeout))
    technology.tap()
    app.buttons[ID.starterConfirm].tap()

    let skip = app.buttons[ID.loadingSkip]
    if !skip.waitForExistence(timeout: timeout) {
      attachHierarchy(app)
      XCTFail("no Skip while loading")
    }
    skip.tap()
    XCTAssertTrue(element(app, ID.home).waitForExistence(timeout: timeout), "app not shown")
    XCTAssertFalse(element(app, ID.root).exists, "onboarding still shown")
  }

  // MARK: - Starter topics

  func testStarterTopicsPickCategoryThenProgressThenFinished() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    app.buttons[ID.starter].tap()

    let confirm = app.buttons[ID.starterConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
    XCTAssertFalse(confirm.isEnabled, "nothing picked yet")
    let technology = element(app, ID.category("technology"))
    XCTAssertTrue(technology.waitForExistence(timeout: timeout))
    technology.tap()
    XCTAssertTrue(confirm.isEnabled)
    confirm.tap()

    assertProgressThenHome(app)
  }

  func testStarterPickerCancelReturnsToWelcome() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    app.buttons[ID.starter].tap()
    let cancel = app.buttons[ID.sheetCancel]
    XCTAssertTrue(cancel.waitForExistence(timeout: timeout))
    cancel.tap()
    assertWelcome(app)
  }

  // MARK: - Import OPML

  func testImportOPMLShowsProgressThenFinished() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    app.buttons[ID.opml].tap()
    assertProgressThenHome(app)
  }

  // MARK: - Paste URL

  func testPasteURLRejectsNonWebAddressThenSubscribesValidOne() {
    let app = launch(stub: .succeed)
    assertWelcome(app)
    app.buttons[ID.pasteURL].tap()

    let field = element(app, ID.pasteField)
    XCTAssertTrue(field.waitForExistence(timeout: timeout))
    field.tap()
    field.typeText("file:///etc/passwd")
    app.buttons[ID.pasteAdd].tap()
    let error = element(app, ID.pasteError)
    XCTAssertTrue(error.waitForExistence(timeout: timeout))
    XCTAssertTrue(app.staticTexts["Only http and https addresses are supported."].exists)
    XCTAssertFalse(element(app, ID.progress).exists, "a rejected address must not start a load")

    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "file:///etc/passwd".count))
    field.typeText("example.com/feed.xml")
    app.buttons[ID.pasteAdd].tap()

    assertProgressThenHome(app)
  }

  // MARK: - All failed → retry / skip

  func testAllFailedOffersRetryBackToWelcomeAndSkip() {
    let app = launch(stub: .fail)
    assertWelcome(app)
    app.buttons[ID.opml].tap()

    XCTAssertTrue(element(app, ID.progress).waitForExistence(timeout: timeout))
    XCTAssertTrue(element(app, ID.allFailed).waitForExistence(timeout: timeout))
    XCTAssertTrue(app.staticTexts["Couldn’t load any feeds"].exists)

    app.buttons[ID.retry].tap()
    assertWelcome(app)

    app.buttons[ID.starter].tap()
    let technology = element(app, ID.category("technology"))
    XCTAssertTrue(technology.waitForExistence(timeout: timeout))
    technology.tap()
    app.buttons[ID.starterConfirm].tap()
    XCTAssertTrue(element(app, ID.allFailed).waitForExistence(timeout: timeout))

    app.buttons[ID.allFailedSkip].tap()
    XCTAssertTrue(element(app, ID.home).waitForExistence(timeout: timeout))
    XCTAssertFalse(element(app, ID.root).exists)
  }
}
