import XCTest

/// First-run onboarding journey (AUR-70, Platform UI tests): welcome → each way in → progress →
/// finished / all failed → retry / skip.
///
/// Launch arguments (honoured by Debug builds only): `-PulseResetFirstRun` forgets a finished first
/// run; `OnboardingStubControl.launchArguments` swaps subscribe / OPML import for offline fakes
/// (and the system file picker for a canned file) that hold until `releaseLoads()`, so no test
/// touches the network or the library and progress is a state to wait for, not a window to catch.
///
/// Every step goes through `UIDriver`, which waits for state instead of reading it once (AUR-82).
/// Taps use `tapRetryingIfDropped` where a second tap is harmless: the router ignores choices
/// outside `welcome` or with a sheet up, loads start only from `welcome`, Add feeds needs the
/// picker up, Try again only works from all-failed, and every other button leaves the screen it is
/// on. The category row is a toggle, so it goes through `select`.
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

  private func launch(resetFirstRun: Bool = true, stub: OnboardingStubControl.Outcome? = nil) -> UIDriver {
    continueAfterFailure = false
    let app = XCUIApplication()
    if resetFirstRun { app.launchArguments += ["-PulseResetFirstRun"] }
    if let stub { app.launchArguments += OnboardingStubControl.launchArguments(stub) }
    app.launch()
    let ui = UIDriver(app: app, testCase: self)
    // Under load the automation session can attach before the app's accessibility server is up,
    // and the first snapshot then fails outright (kAXErrorServerNotFound) instead of waiting.
    // Foreground state comes from XCTest's process monitoring, not an accessibility snapshot.
    // This only narrows the window: the wait starts after `launch()` returns, and the first
    // query after it can still beat the server.
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: ui.timeout), "app never reached the foreground")
    return ui
  }

  private func assertWelcome(_ ui: UIDriver, file: StaticString = #filePath, line: UInt = #line) {
    ui.waitFor(ui.element(ID.root), "onboarding not shown", file: file, line: line)
    ui.waitFor(ui.app.staticTexts["Welcome to Pulse"], "welcome title missing", file: file, line: line)
    for id in [ID.starter, ID.opml, ID.pasteURL, ID.skip] {
      ui.waitFor(ui.app.buttons[id], "\(id) missing", file: file, line: line)
    }
  }

  /// Progress shows (the stubbed load is held), then once released onboarding finishes and hands
  /// over to the app.
  private func assertProgressThenHome(_ ui: UIDriver, file: StaticString = #filePath, line: UInt = #line) {
    ui.waitFor(ui.element(ID.progress), "no progress", file: file, line: line)
    OnboardingStubControl.releaseLoads()
    ui.waitFor(ui.element(ID.home), "app not shown", file: file, line: line)
    ui.waitUntilGone(ui.element(ID.root), "onboarding still shown", file: file, line: line)
  }

  /// Opens the starter picker and selects Technology once the catalog has loaded.
  private func pickTechnology(_ ui: UIDriver, file: StaticString = #filePath, line: UInt = #line) {
    let technology = ui.element(ID.category("technology"))
    ui.tapRetryingIfDropped(ui.app.buttons[ID.starter], "starter", until: technology, "technology row missing",
                            file: file, line: line)
    ui.select(technology, "technology row", file: file, line: line)
    ui.waitUntil(ui.app.buttons[ID.starterConfirm], "isEnabled == true", "Add feeds not enabled after picking a category",
                 file: file, line: line)
  }

  // MARK: - Skip; first run is remembered

  func testFirstLaunchShowsWelcomeAndSkipDismissesForGood() {
    let ui = launch()
    assertWelcome(ui)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.skip], "skip", until: ui.element(ID.home), "app not shown")
    ui.waitUntilGone(ui.element(ID.root), "onboarding still shown")

    ui.app.terminate()
    let relaunched = launch(resetFirstRun: false)
    relaunched.waitFor(relaunched.element(ID.home), "app not shown after relaunch")
    relaunched.waitUntilGone(relaunched.element(ID.root), "onboarding shown after relaunch")
  }

  // MARK: - Skip while loading (r1): a slow load never traps first run

  func testSkipWhileLoadingGoesStraightToTheApp() {
    let ui = launch(stub: .succeed)
    assertWelcome(ui)
    pickTechnology(ui)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.starterConfirm], "Add feeds", until: ui.app.buttons[ID.loadingSkip],
                            "not loading")

    // The stubbed load is never released: it is still loading when Skip is tapped.
    ui.tapRetryingIfDropped(ui.app.buttons[ID.loadingSkip], "Skip while loading", until: ui.element(ID.home),
                            "app not shown")
    ui.waitUntilGone(ui.element(ID.root), "onboarding still shown")
  }

  // MARK: - Starter topics

  func testStarterTopicsPickCategoryThenProgressThenFinished() {
    let ui = launch(stub: .succeed)
    assertWelcome(ui)
    let confirm = ui.app.buttons[ID.starterConfirm]
    let technology = ui.element(ID.category("technology"))
    ui.tapRetryingIfDropped(ui.app.buttons[ID.starter], "starter", until: technology, "technology row missing")
    XCTAssertFalse(confirm.isEnabled, "nothing picked yet")  // initial state, no tap pending
    ui.select(technology, "technology row")
    ui.waitUntil(confirm, "isEnabled == true", "Add feeds not enabled after picking a category")
    ui.tapRetryingIfDropped(confirm, "Add feeds", until: ui.element(ID.progress), "no progress")

    assertProgressThenHome(ui)
  }

  func testStarterPickerCancelReturnsToWelcome() {
    let ui = launch(stub: .succeed)
    assertWelcome(ui)
    let cancel = ui.app.buttons[ID.sheetCancel]
    ui.tapRetryingIfDropped(ui.app.buttons[ID.starter], "starter", until: cancel, "picker not shown")
    ui.tapRetryingIfDropped(cancel, "Cancel", until: cancel, is: "exists == false", "picker still shown")
    assertWelcome(ui)
  }

  // MARK: - Import OPML

  func testImportOPMLShowsProgressThenFinished() {
    let ui = launch(stub: .succeed)
    assertWelcome(ui)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.opml], "Import OPML", until: ui.element(ID.progress), "no progress")
    assertProgressThenHome(ui)
  }

  // MARK: - Paste URL

  func testPasteURLRejectsNonWebAddressThenSubscribesValidOne() {
    let ui = launch(stub: .succeed)
    assertWelcome(ui)
    let field = ui.element(ID.pasteField)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.pasteURL], "Paste URL", until: field, "URL field missing")

    let rejected = "file:///etc/passwd"
    ui.focus(field, "URL field")
    field.typeText(rejected)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.pasteAdd], "Add", until: ui.element(ID.pasteError),
                            "no rejection message")
    ui.waitFor(ui.app.staticTexts["Only http and https addresses are supported."], "rejection text missing")
    // The rejection has rendered, so a load would have started by now.
    XCTAssertFalse(ui.element(ID.progress).exists, "a rejected address must not start a load")

    ui.focus(field, "URL field")
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: rejected.count))
    field.typeText("example.com/feed.xml")
    ui.waitUntil(field, "value == 'example.com/feed.xml'", "field not replaced")
    ui.tapRetryingIfDropped(ui.app.buttons[ID.pasteAdd], "Add", until: ui.element(ID.progress), "no progress")

    assertProgressThenHome(ui)
  }

  // MARK: - All failed → retry / skip

  func testAllFailedOffersRetryBackToWelcomeAndSkip() {
    let ui = launch(stub: .fail)
    assertWelcome(ui)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.opml], "Import OPML", until: ui.element(ID.progress), "no progress")
    OnboardingStubControl.releaseLoads()  // from here on every stubbed load fails at once
    ui.waitFor(ui.element(ID.allFailed), "all-failed not shown")
    ui.waitFor(ui.app.staticTexts["Couldn’t load any feeds"], "all-failed text missing")

    ui.tapRetryingIfDropped(ui.app.buttons[ID.retry], "Try again", until: ui.element(ID.allFailed),
                            is: "exists == false", "still all failed")
    assertWelcome(ui)

    pickTechnology(ui)
    ui.tapRetryingIfDropped(ui.app.buttons[ID.starterConfirm], "Add feeds", until: ui.element(ID.allFailed),
                            "all-failed not shown after retry")

    ui.tapRetryingIfDropped(ui.app.buttons[ID.allFailedSkip], "Skip", until: ui.element(ID.home), "app not shown")
    ui.waitUntilGone(ui.element(ID.root), "onboarding still shown")
  }
}
