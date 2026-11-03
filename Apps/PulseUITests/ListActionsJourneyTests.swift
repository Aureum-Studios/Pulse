import XCTest

/// AUR-52 test seam "UI bulk + settings" (iPhone): row swipes, multi-select bulk hide behind a
/// confirmation, the unread filter, and Settings (text size, unread badge, cache clear, iCloud).
/// `-PulseUITestArticles` seeds a known library (`UITestArticles` in the app mirrors `Seed`).
@MainActor
final class ListActionsJourneyTests: XCTestCase {
  private enum Seed {
    static let savedUnreadOne = "seed-1"
    static let savedReadTwo = "seed-2"
    static let savedUnreadThree = "seed-3"
    static let starredFour = "seed-4"
  }

  // Identifiers mirror ItemActions / SettingsPresentation (the UI test bundle doesn't link the package).
  private enum ID {
    static func row(_ id: String) -> String { "itemList.row.\(id)" }
    static let select = "itemList.select"
    static let done = "itemList.done"
    static let filter = "itemList.filter"
    static let bulkHide = "itemList.bulk.hide"
    static let bulkStar = "itemList.bulk.star"
    static let confirmHide = "itemList.confirm.hide"
    static let selectedCount = "itemList.selectedCount"
    static let empty = "itemList.empty"
    static let textSize = "settings.textSize"
    static let textSizeReset = "settings.textSize.reset"
    static let badge = "settings.unreadBadge"
    static let cacheSize = "settings.cacheSize"
    static let clearCache = "settings.clearCache"
    static let clearCacheConfirm = "settings.clearCache.confirm"
    static let iCloud = "settings.iCloudStatus"
  }

  private enum Tab: Int {
    case today, following, saved, settings
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!

  override func setUp() async throws {
    continueAfterFailure = false
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone journey")
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseUITestArticles", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    // The seeded library has a subscription, so first run normally skips onboarding (AUR-43);
    // if the decision times out first, skip it by hand.
    let skip = app.buttons["onboarding.choice.skip"]
    let tabBar = app.tabBars.firstMatch
    let deadline = Date().addingTimeInterval(timeout * 2)
    while Date() < deadline, !tabBar.exists {
      if skip.exists { skip.tap() }
      _ = tabBar.waitForExistence(timeout: 1)
    }
    XCTAssertTrue(tabBar.exists, "shell not shown")
  }

  // MARK: - Helpers

  private func tap(_ tab: Tab) {
    app.tabBars.firstMatch.buttons.element(boundBy: tab.rawValue).tap()
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func open(_ link: String) {
    tap(.saved)
    let button = app.buttons["shell.link.\(link)"]
    XCTAssertTrue(button.waitForExistence(timeout: timeout))
    button.tap()
    // Under heavy load the first tap on a list row is sometimes dropped; tap again once.
    let destination = element("shell.destination.\(link)")
    if !destination.waitForExistence(timeout: timeout), button.exists { button.tap() }
    XCTAssertTrue(destination.waitForExistence(timeout: timeout))
  }

  private func assertShows(_ id: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail("\(id) not shown. \(message)", file: file, line: line)
    }
  }

  private func assertGone(_ id: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element(id))
    if XCTWaiter().wait(for: [gone], timeout: timeout) != .completed {
      attachHierarchy()
      XCTFail("\(id) still shown. \(message)", file: file, line: line)
    }
  }

  private func attachHierarchy() {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func chooseFilter(_ title: String) {
    element(ID.filter).tap()
    let option = app.buttons[title].firstMatch
    XCTAssertTrue(option.waitForExistence(timeout: timeout), "\(title) filter option")
    option.tap()
  }

  // MARK: - Lists

  func testSwipeStarOnASavedArticleShowsItInStarred() {
    open("readLater")
    let row = element(ID.row(Seed.savedUnreadOne))
    XCTAssertTrue(row.waitForExistence(timeout: timeout))
    row.swipeLeft()
    let star = app.buttons["Star"].firstMatch
    XCTAssertTrue(star.waitForExistence(timeout: timeout), "trailing swipe shows Star")
    star.tap()

    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["shell.link.starred"].tap()
    assertShows(ID.row(Seed.savedUnreadOne), "starred by swipe")
    assertShows(ID.row(Seed.starredFour))
  }

  func testSwipeMarksReadAndTheUnreadFilterHidesIt() {
    open("readLater")
    chooseFilter("Unread")
    assertShows(ID.row(Seed.savedUnreadOne))
    assertGone(ID.row(Seed.savedReadTwo), "read articles are filtered out")

    element(ID.row(Seed.savedUnreadOne)).swipeRight()
    let markRead = app.buttons["Mark as Read"].firstMatch
    XCTAssertTrue(markRead.waitForExistence(timeout: timeout), "leading swipe shows Mark as Read")
    markRead.tap()
    assertGone(ID.row(Seed.savedUnreadOne), "marked read leaves the unread list")

    chooseFilter("All")
    assertShows(ID.row(Seed.savedUnreadOne))
    assertShows(ID.row(Seed.savedReadTwo))
  }

  func testBulkHideAsksFirstThenRemovesTheSelection() {
    open("readLater")
    assertShows(ID.row(Seed.savedUnreadOne))
    element(ID.select).tap()
    element(ID.row(Seed.savedUnreadOne)).tap()
    element(ID.row(Seed.savedReadTwo)).tap()
    XCTAssertTrue(element(ID.selectedCount).waitFor(label: "2 selected", timeout: timeout), "both rows selected")

    element(ID.bulkHide).tap()
    XCTAssertTrue(app.staticTexts["Hide 2 articles?"].waitForExistence(timeout: timeout), "confirmation shown")
    // iOS 26 shows the dialog as a popover without its Cancel button; tapping outside it
    // (the popover's dismiss region, below the popover) cancels.
    let cancel = app.buttons["itemList.confirm.cancel"].firstMatch
    if cancel.waitForExistence(timeout: 2) {
      cancel.tap()
    } else {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
    }
    assertGone("Hide 2 articles?", "dialog dismissed")
    assertShows(ID.row(Seed.savedUnreadOne), "cancel keeps the articles")
    assertShows(ID.row(Seed.savedReadTwo))

    element(ID.bulkHide).tap()
    let confirm = app.buttons["Hide 2 Articles"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
    confirm.tap()
    assertGone(ID.row(Seed.savedUnreadOne), "hidden")
    assertGone(ID.row(Seed.savedReadTwo), "hidden")
    assertShows(ID.row(Seed.savedUnreadThree), "not selected, still listed")
    XCTAssertFalse(element(ID.done).exists, "selection ends after the action")
  }

  func testBulkStarAppliesWithoutConfirmation() {
    open("readLater")
    assertShows(ID.row(Seed.savedUnreadOne))
    element(ID.select).tap()
    element(ID.row(Seed.savedUnreadOne)).tap()
    element(ID.row(Seed.savedUnreadThree)).tap()
    element(ID.bulkStar).tap()
    assertGone(ID.done, "selection ends after the action")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["shell.link.starred"].tap()
    assertShows(ID.row(Seed.savedUnreadOne))
    assertShows(ID.row(Seed.savedUnreadThree))
  }

  // MARK: - Settings

  func testSettingsTextSizeBadgeCacheAndICloud() {
    tap(.settings)
    assertShows("shell.destination.settings")

    let textSize = element(ID.textSize)
    XCTAssertTrue(textSize.waitForExistence(timeout: timeout))
    XCTAssertEqual(textSize.value as? String, "100%")
    textSize.buttons.element(boundBy: 1).tap()  // Stepper increment
    XCTAssertTrue(textSize.waitFor(value: "110%", timeout: timeout), "text size steps live")
    assertShows(ID.textSizeReset)
    element(ID.textSizeReset).tap()
    XCTAssertTrue(textSize.waitFor(value: "100%", timeout: timeout))

    let badge = app.switches[ID.badge].firstMatch
    XCTAssertTrue(badge.waitForExistence(timeout: timeout))
    XCTAssertEqual(badge.value as? String, "0")
    // A tap on the Toggle's centre lands on its label, which doesn't flip a Form toggle on iOS 26;
    // tap the switch itself (trailing edge of the row).
    badge.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    // Turning the badge on may ask for notification permission (system alert).
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(badge.waitFor(value: "1", timeout: timeout), "badge toggle applies")

    let size = element(ID.cacheSize)
    app.swipeUp()
    XCTAssertTrue(size.waitForExistence(timeout: timeout))
    let before = size.value as? String
    XCTAssertNotEqual(before, "Calculating…")
    element(ID.clearCache).tap()
    let confirm = app.buttons[ID.clearCacheConfirm].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: timeout), "clear asks first")
    confirm.tap()
    let shrank = expectation(for: NSPredicate(format: "value != %@", before ?? ""), evaluatedWith: size)
    XCTAssertEqual(XCTWaiter().wait(for: [shrank], timeout: timeout), .completed, "size updates after clearing")

    assertShows(ID.iCloud, "iCloud status row")
  }
}

extension XCUIElement {
  fileprivate func waitFor(label: String, timeout: TimeInterval) -> Bool {
    let predicate = NSPredicate(format: "label == %@", label)
    return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
  }

  fileprivate func waitFor(value: String, timeout: TimeInterval) -> Bool {
    let predicate = NSPredicate(format: "value == %@", value)
    return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
  }
}
