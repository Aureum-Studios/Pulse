import XCTest

/// Saved + reader journey (AUR-50): open an article from Starred → swipe next / previous through
/// the list → star / save / mark unread from the reader → the item shows in the right Saved list
/// after the Starred / Read Later switch. Seeds three Starred items with `-PulseSeedSavedFixture`
/// (Debug only), newest first: One, Two, Three. The behaviour behind each control is unit-tested
/// in `ReaderSessionTests`, `SyncStoreReaderTests` and `SavedReaderNavigationTests`.
@MainActor
final class SavedReaderJourneyTests: XCTestCase {
  // Identifiers mirror the app (`ShellDestination.accessibilityID`, SavedListScreen, ReaderScreen).
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let starred = "shell.destination.starred"
    static let readLater = "shell.destination.readLater"
    static let starredLink = "shell.link.starred"
    static let star = "reader.star"
    static let save = "reader.save"
    static let toggleRead = "reader.toggleRead"
    static let share = "reader.share"
    static let openOriginal = "reader.openOriginal"
    static let textLarger = "reader.textLarger"
    static func row(_ n: Int) -> String { "saved.row.pulse.fixture.\(n)" }
    static func sidebar(_ name: String) -> String { "shell.sidebar.\(name)" }
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!
  private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  private func launchPastOnboarding(file: StaticString = #filePath, line: UInt = #line) {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseSeedSavedFixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown", file: file, line: line)
    skip.tap()
    XCTAssertTrue(element(ID.home).waitForExistence(timeout: timeout), "Today not shown", file: file, line: line)
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// The reader's content view (a container around the web view, so match any element type).
  private var article: XCUIElement { app.descendants(matching: .any)["reader.content"].firstMatch }

  private func assertShows(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) { failWithHierarchy("\(id) not shown", file: file, line: line) }
  }

  private func assertGone(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    let gone = NSPredicate(format: "exists == false")
    let result = XCTWaiter.wait(for: [expectation(for: gone, evaluatedWith: element(id))], timeout: timeout)
    if result != .completed { failWithHierarchy("\(id) still shown", file: file, line: line) }
  }

  /// The reader has `title` open (the web view's accessibility value; its rendered text isn't
  /// waited on, since WebKit's own accessibility tree can lag far behind under load).
  private func assertReading(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
    let matches = NSPredicate(format: "value == %@", title)
    let result = XCTWaiter.wait(for: [expectation(for: matches, evaluatedWith: article)], timeout: timeout)
    if result != .completed {
      failWithHierarchy("reader not showing \(title)", file: file, line: line)
    }
  }

  private func assertLabel(_ id: String, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
    let matches = NSPredicate(format: "label == %@", label)
    let result = XCTWaiter.wait(for: [expectation(for: matches, evaluatedWith: app.buttons[id])], timeout: timeout)
    if result != .completed {
      failWithHierarchy("\(id) label \(app.buttons[id].label), expected \(label)", file: file, line: line)
    }
  }

  /// Waits before tapping: under load the next screen can lag the previous tap.
  private func tap(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    if !target.waitForExistence(timeout: timeout) {
      failWithHierarchy("\(target) not shown", file: file, line: line)
    }
    target.tap()
  }

  /// Taps a tab-bar button until it is selected. Right after launch on a loaded simulator the tab
  /// bar can drop a tap while the app settles (seen: Today stayed selected), and a tab tap is
  /// idempotent, so it is retried rather than failing the journey on the first miss.
  private func selectTab(_ tab: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    let selected = NSPredicate(format: "isSelected == true")
    for _ in 0..<3 {
      tap(tab, file: file, line: line)
      if XCTWaiter.wait(for: [expectation(for: selected, evaluatedWith: tab)], timeout: 5) == .completed { return }
    }
    failWithHierarchy("\(tab) not selected", file: file, line: line)
  }

  private func failWithHierarchy(_ message: String, file: StaticString, line: UInt) {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
    XCTFail(message, file: file, line: line)
  }

  /// Pages the reader with a slow horizontal drag through the middle of the article (`dx` < 0 is
  /// next). Not `swipeLeft()` / `swipeRight()`: their quick synthetic flick can reach a loaded
  /// simulator with too few touch moves for the reader's pan to recognize (seen: the item didn't
  /// change), and they start near the element's edge, where the system's back / sidebar edge
  /// gestures live. 150 pt is well past `ReaderSwipe.minimumDistance` and stays clear of both edges.
  private func drag(_ dx: CGFloat) {
    let start = article.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .slow,
      thenHoldForDuration: 0)
  }

  /// Reader on item Two: opened (so marked read), swipes next / previous, then on One: save, unstar,
  /// mark unread. Shared by both layouts.
  private func readSwipeStarSaveFromTwo() {
    assertReading("Fixture Two")
    // Opening marks it read (story 74).
    assertLabel(ID.toggleRead, "Mark as Unread")
    for id in [ID.share, ID.openOriginal, ID.textLarger, ID.star, ID.save] { assertShows(id) }

    drag(-150)
    assertReading("Fixture Three")
    drag(150)
    assertReading("Fixture Two")
    drag(150)
    assertReading("Fixture One")

    assertLabel(ID.star, "Unstar")
    assertLabel(ID.save, "Save for Later")
    tap(app.buttons[ID.save])
    assertLabel(ID.save, "Remove from Saved for Later")
    tap(app.buttons[ID.star])
    assertLabel(ID.star, "Star")
    // Independent: unstarring kept it in Read Later.
    assertLabel(ID.save, "Remove from Saved for Later")
    tap(app.buttons[ID.toggleRead])
    assertLabel(ID.toggleRead, "Mark as Read")
  }

  func testPhoneReaderSwipesStarsSavesAndTheItemShowsInSaved() throws {
    try XCTSkipIf(isPad, "iPhone layout")
    launchPastOnboarding()
    selectTab(app.tabBars.firstMatch.buttons.element(boundBy: 2))  // Saved
    tap(app.buttons[ID.starredLink])
    assertShows(ID.starred)
    for n in 1...3 { assertShows(ID.row(n)) }
    tap(app.buttons[ID.row(2)])

    readSwipeStarSaveFromTwo()

    tap(app.navigationBars.buttons.element(boundBy: 0))  // back to Starred
    assertShows(ID.starred)
    assertGone(ID.row(1))
    assertShows(ID.row(2))

    tap(app.segmentedControls.buttons["Read Later"])
    assertShows(ID.readLater)
    assertShows(ID.row(1))
    assertGone(ID.row(2))
    tap(app.buttons[ID.row(1)])
    assertReading("Fixture One")
    assertLabel(ID.star, "Star")
    assertLabel(ID.save, "Remove from Saved for Later")
    // Opening it again marks it read again.
    assertLabel(ID.toggleRead, "Mark as Unread")

    // Remove from Read Later from the reader (story 62): the list empties.
    tap(app.buttons[ID.save])
    tap(app.navigationBars.buttons.element(boundBy: 0))
    assertShows(ID.readLater)
    assertGone(ID.row(1))
    tap(app.segmentedControls.buttons["Starred"])
    assertShows(ID.starred)
    assertShows(ID.row(2))
  }

  func testPadReaderOpensInTheDetailColumnAndTheSwitchFollowsTheSidebar() throws {
    try XCTSkipUnless(isPad, "iPad layout")
    launchPastOnboarding()
    tap(element(ID.sidebar("starred")))
    assertShows(ID.starred)
    tap(app.buttons[ID.row(2)])

    readSwipeStarSaveFromTwo()

    assertGone(ID.row(1))
    tap(app.segmentedControls.buttons["Read Later"])
    assertShows(ID.readLater)
    assertShows(ID.row(1))
  }
}
