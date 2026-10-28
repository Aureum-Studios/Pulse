import XCTest

/// App shell smoke (AUR-47): after first run, iPhone shows the Today / Following / Saved / Settings
/// tab bar and iPad the sidebar with the reader column; every destination opens; rotating keeps the
/// layout and the place (no relaunch). The layout rule itself (Split View, Stage Manager, Mac
/// windows) is unit-tested in `Tests/AppShellTests`.
@MainActor
final class AppShellSmokeTests: XCTestCase {
  // Identifiers mirror `ShellDestination.accessibilityID` (the UI test bundle doesn't link the package).
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let reader = "shell.reader.placeholder"
    static func destination(_ name: String) -> String { "shell.destination.\(name)" }
    static func sidebar(_ name: String) -> String { "shell.sidebar.\(name)" }
    static func link(_ name: String) -> String { "shell.link.\(name)" }
    static func root(_ tab: String) -> String { "shell.root.\(tab)" }
  }

  /// Tab bar order (`ShellTab.allCases`). SwiftUI doesn't put identifiers on tab-bar buttons, so
  /// taps go by position; the labels are asserted once, in English (the language is pinned).
  private enum Tab: Int {
    case today, following, saved, settings
  }

  private func tap(_ tab: Tab) {
    app.tabBars.firstMatch.buttons.element(boundBy: tab.rawValue).tap()
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!

  /// Fresh first run, skipped: the shell is what comes after onboarding.
  private func launchPastOnboarding(file: StaticString = #filePath, line: UInt = #line) {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += ["-PulseResetFirstRun", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown", file: file, line: line)
    skip.tap()
    XCTAssertTrue(element(ID.home).waitForExistence(timeout: timeout), "Today not shown after onboarding", file: file, line: line)
  }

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

  // MARK: - iPhone

  func testPhoneTabBarHasTodayFollowingSavedSettingsAndEachOpens() throws {
    try XCTSkipIf(isPad, "iPhone layout")
    launchPastOnboarding()
    let tabBar = app.tabBars.firstMatch
    XCTAssertTrue(tabBar.waitForExistence(timeout: timeout))
    XCTAssertEqual(tabBar.buttons.allElementsBoundByIndex.map(\.label), ["Today", "Following", "Saved", "Settings"])

    // Following root lists All Following (+ folders); the row pushes its feed list (PQ2).
    tap(.following)
    assertShows(ID.root("following"))
    app.buttons[ID.link("following")].tap()
    assertShows(ID.destination("following"))
    tap(.saved)
    assertShows(ID.root("saved"))
    app.buttons[ID.link("starred")].tap()
    assertShows(ID.destination("starred"))
    tap(.settings)
    assertShows(ID.destination("settings"))
    tap(.today)
    assertShows(ID.home)
  }

  func testPhoneRotationKeepsTheTabBarAndThePlace() throws {
    try XCTSkipIf(isPad, "iPhone layout")
    launchPastOnboarding()
    let tabBar = app.tabBars.firstMatch
    XCTAssertTrue(tabBar.waitForExistence(timeout: timeout))
    tap(.saved)
    app.buttons[ID.link("readLater")].tap()
    assertShows(ID.destination("readLater"))

    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    XCTAssertTrue(tabBar.waitForExistence(timeout: timeout), "tab bar gone in landscape")
    assertShows(ID.destination("readLater"))
    tap(.today)
    assertShows(ID.home)
    tap(.saved)
    assertShows(ID.destination("readLater"))
  }

  // MARK: - iPad

  func testPadSidebarListsEverySectionAndShowsTheReaderColumn() throws {
    try XCTSkipUnless(isPad, "iPad layout")
    launchPastOnboarding()
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    for name in ["today", "following", "starred", "readLater", "settings"] {
      assertShows(ID.sidebar(name))
    }
    assertShows(ID.reader)
    XCTAssertFalse(app.tabBars.firstMatch.exists, "tab bar shown in the split view")

    element(ID.sidebar("following")).tap()
    assertShows(ID.destination("following"))
    element(ID.sidebar("readLater")).tap()
    assertShows(ID.destination("readLater"))
    element(ID.sidebar("settings")).tap()
    assertShows(ID.destination("settings"))
    element(ID.sidebar("today")).tap()
    assertShows(ID.home)
  }
}
