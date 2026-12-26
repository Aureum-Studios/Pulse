import XCTest

/// Today widget deep links (AUR-56): a `studios.aureum.pulse://article` URL opens the article over
/// Today in the running app, with no relaunch, and Done returns to where the user was. The URL
/// format and the routing are unit-tested (`PulseDeepLinkTests`, `AppShellTests`); this proves the
/// scheme is registered and the app opens it. A story that's gone shows the "no longer available"
/// state rather than an error. These launches pass `-Pulse…` arguments, so the real widget
/// snapshot is never written (`WidgetSnapshotIsolation`).
@MainActor
final class WidgetDeepLinkTests: XCTestCase {
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let missing = "widget.article.missing"
    static let done = "widget.article.done"
    static func root(_ tab: String) -> String { "shell.root.\(tab)" }
    static func sidebar(_ name: String) -> String { "shell.sidebar.\(name)" }
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!
  private let goneStory = URL(string: "studios.aureum.pulse://article?item=aur56-ui-missing-item&feed=https%3A%2F%2Fexample.com%2Ffeed")!

  private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func assertShows(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) {
      let attachment = XCTAttachment(string: app.debugDescription)
      attachment.name = "hierarchy"
      attachment.lifetime = .keepAlways
      add(attachment)
      XCTFail("\(id) not shown", file: file, line: line)
    }
  }

  private func launch() {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += ["-PulseUITest", "-PulseResetFirstRun", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
  }

  private func skipOnboarding() {
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown")
    skip.tap()
    // `XCUIApplication.open(_:)` forwards `app.launchArguments`; drop the one-shot reset flag so
    // opening a deep link after onboarding stays past first run while keeping `-PulseUITest`.
    app.launchArguments.removeAll { $0 == "-PulseResetFirstRun" }
  }

  func testDeepLinkOpensOverTodayAndDoneReturns() throws {
    launch()
    skipOnboarding()
    assertShows(ID.home)
    // Somewhere other than Today first: the link switches to Today and opens the story there.
    if isPad {
      element(ID.sidebar("settings")).tap()
    } else {
      app.tabBars.firstMatch.buttons.element(boundBy: 2).tap()  // Saved
      assertShows(ID.root("saved"))
    }

    app.open(goneStory)
    assertShows(ID.missing)
    XCTAssertEqual(app.state, .runningForeground)
    XCTAssertTrue(app.staticTexts["This story is no longer available"].exists)

    app.buttons[ID.done].tap()
    XCTAssertTrue(element(ID.missing).waitForNonExistence(timeout: timeout), "article still shown after Done")
    assertShows(ID.home)
  }

  /// A link that arrives during first run waits, then opens once onboarding is dismissed.
  func testDeepLinkDuringOnboardingOpensAfterIt() throws {
    launch()
    XCTAssertTrue(app.buttons[ID.skip].waitForExistence(timeout: timeout), "onboarding not shown")
    app.open(goneStory)
    skipOnboarding()
    assertShows(ID.missing)
    app.buttons[ID.done].tap()
    XCTAssertTrue(element(ID.missing).waitForNonExistence(timeout: timeout))
    assertShows(ID.home)
  }

  func testForeignLinkIsIgnored() throws {
    launch()
    skipOnboarding()
    assertShows(ID.home)
    app.open(URL(string: "studios.aureum.pulse://settings")!)
    XCTAssertFalse(element(ID.missing).waitForExistence(timeout: 3))
    assertShows(ID.home)
  }
}
