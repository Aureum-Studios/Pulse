import XCTest

/// UI journey "Following" (AUR-49): the grid of followed feeds with unread counts and health flags,
/// sorted by name or grouped by folder; a feed's newest-first list with the unread filter, Mark All
/// Read, last update, problem and rename; single and multi unsubscribe, each confirmed first. Runs on the Debug fixture library (`-PulseUITestLibrary following`,
/// `Apps/Pulse/UITestLibrary.swift`): an in-memory store, refresh offline, nothing on the network.
/// The rules themselves are unit-tested in `Tests/FollowingTests` and `Tests/FollowingLibraryTests`.
@MainActor
final class FollowingJourneyTests: XCTestCase {
  // Identifiers mirror `FollowingAccessibilityID` / `ShellDestination` (the UI test bundle doesn't
  // link the package); feed ids mirror `UITestLibrary`.
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let grid = "shell.destination.following"
    static let link = "shell.link.following"
    static let sidebar = "shell.sidebar.following"
    static let sort = "following.sort"
    static func tile(_ feed: String) -> String { "following.tile.\(feed)" }
    static func section(_ id: String) -> String { "following.section.\(id)" }
    static let select = "following.select"
    static let unsubscribeSelected = "following.unsubscribeSelected"
    static func feed(_ feed: String) -> String { "shell.destination.feed.\(feed)" }
    static func item(_ id: String) -> String { "feed.item.\(id)" }
    static let markAllRead = "feed.markAllRead"
    static let lastUpdated = "feed.lastUpdated"
    static let problem = "feed.problem"
    static let retry = "feed.retry"
    static let more = "feed.more"
    static let rename = "feed.rename"
    static let unsubscribe = "feed.unsubscribe"
  }

  private enum Feed {
    static let alpha = "https://alpha.example/feed"
    static let beta = "https://beta.example/feed"
    static let gamma = "https://gamma.example/feed"
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!
  private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  override func setUp() async throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseUITestLibrary", "following", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
      // The fixture's sync is isolated anyway; pin the status so a CloudKit build behaves the same.
      "-PulseForceCloudAccountStatus", "couldNotDetermine",
    ]
    app.launch()
    // Local-only sessions can't confirm a sync round, so first run shows; skip it.
    let skip = app.buttons[ID.skip]
    if skip.waitForExistence(timeout: timeout) { skip.tap() }
    assertShows(ID.home)
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func assertShows(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail("\(id) not shown", file: file, line: line)
    }
  }

  private func attachHierarchy() {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// All Following: the iPhone Following tab's first row, the iPad sidebar's Following row.
  private func openAllFollowing() {
    if isPad {
      element(ID.sidebar).tap()
    } else {
      app.tabBars.firstMatch.buttons.element(boundBy: 1).tap()
      app.buttons[ID.link].tap()
    }
    assertShows(ID.grid)
  }

  private func tile(_ feed: String) -> XCUIElement { element(ID.tile(feed)) }

  func testGridShowsEveryFeedWithItsUnreadCount() {
    openAllFollowing()
    for feed in [Feed.alpha, Feed.beta, Feed.gamma] { assertShows(ID.tile(feed)) }
    XCTAssertEqual(tile(Feed.alpha).label, "Alpha Daily")
    XCTAssertEqual(tile(Feed.alpha).value as? String, "2 unread")
    XCTAssertEqual(tile(Feed.beta).value as? String, "1 unread")
    // Gamma is seeded past the health threshold (story 20); the others update fine.
    XCTAssertEqual(tile(Feed.gamma).value as? String, "0 unread, Not updating")
  }

  func testSortByFolderGroupsTheGridAndBackByName() {
    openAllFollowing()
    XCTAssertFalse(element(ID.section("folder.news")).exists, "sorted by name has no sections")
    element(ID.sort).tap()
    app.buttons["Folder"].tap()
    assertShows(ID.section("folder.news"))
    assertShows(ID.section("folder.tech"))
    assertShows(ID.section("unfiled"))
    element(ID.sort).tap()
    app.buttons["Name"].tap()
    XCTAssertTrue(element(ID.section("folder.news")).waitForNonExistence(timeout: timeout))
  }

  // MARK: Feed screen

  private func open(_ feed: String) {
    openAllFollowing()
    tile(feed).tap()
    assertShows(ID.feed(feed))
  }

  private func backToFollowing() {
    // The back button (its label is the grid's title).
    app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
    assertShows(ID.grid)
  }

  private func item(_ feed: String, _ id: String) -> XCUIElement { element(ID.item("\(feed)#\(id)")) }

  func testFeedListsNewestFirstFiltersUnreadAndMarksAllRead() {
    open(Feed.alpha)
    for id in ["a1", "a2", "a3"] { assertShows(ID.item("\(Feed.alpha)#\(id)")) }
    XCTAssertLessThan(item(Feed.alpha, "a3").frame.minY, item(Feed.alpha, "a2").frame.minY, "newest first")
    XCTAssertLessThan(item(Feed.alpha, "a2").frame.minY, item(Feed.alpha, "a1").frame.minY)
    XCTAssertEqual(element(ID.lastUpdated).label, "Updated: 10 minutes ago")

    app.buttons["Unread"].firstMatch.tap()
    XCTAssertTrue(item(Feed.alpha, "a1").waitForNonExistence(timeout: timeout), "read items leave the Unread list")
    XCTAssertTrue(item(Feed.alpha, "a3").exists)

    element(ID.markAllRead).tap()
    assertShows("No Unread Items")
    XCTAssertFalse(element(ID.markAllRead).isEnabled, "nothing left to mark")
    backToFollowing()
    XCTAssertEqual(tile(Feed.alpha).value as? String, "0 unread")
  }

  func testFailingFeedSaysWhyAndWhenItLastUpdated() {
    open(Feed.gamma)
    XCTAssertEqual(element(ID.problem).label, "The last 3 updates failed: the server returned error 503.")
    XCTAssertEqual(element(ID.lastUpdated).label, "Updated: Never")
    XCTAssertTrue(element(ID.retry).exists)
  }

  func testRenameShowsTheNewNameInTheGrid() {
    open(Feed.alpha)
    element(ID.more).tap()
    element(ID.rename).tap()
    let field = app.alerts.textFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: timeout))
    field.clearAndType("My Alpha")
    app.alerts.buttons["Save"].tap()
    XCTAssertTrue(app.navigationBars["My Alpha"].waitForExistence(timeout: timeout))
    backToFollowing()
    XCTAssertEqual(tile(Feed.alpha).label, "My Alpha")
  }

  func testUnsubscribeAsksFirstAndCancelKeepsTheFeed() {
    open(Feed.beta)
    element(ID.more).tap()
    element(ID.unsubscribe).tap()
    XCTAssertTrue(app.staticTexts["Unsubscribe from “Beta News”?"].waitForExistence(timeout: timeout))
    app.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(element(ID.feed(Feed.beta)).exists, "cancel keeps the feed")

    element(ID.more).tap()
    element(ID.unsubscribe).tap()
    let confirm = app.buttons["Unsubscribe"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: timeout))
    confirm.tap()
    assertShows(ID.grid)
    XCTAssertTrue(tile(Feed.beta).waitForNonExistence(timeout: timeout))
    XCTAssertTrue(tile(Feed.alpha).exists)
  }

  func testSelectSeveralFeedsAndUnsubscribeAfterConfirming() {
    openAllFollowing()
    element(ID.select).tap()
    XCTAssertTrue(element(ID.unsubscribeSelected).waitForExistence(timeout: timeout), "select mode shows Unsubscribe…")
    XCTAssertFalse(element(ID.unsubscribeSelected).isEnabled, "nothing selected yet")
    tile(Feed.alpha).tap()
    tile(Feed.gamma).tap()
    XCTAssertTrue(tile(Feed.alpha).isSelected)
    element(ID.unsubscribeSelected).tap()
    XCTAssertTrue(app.staticTexts["Unsubscribe from 2 feeds?"].waitForExistence(timeout: timeout))
    app.buttons["Unsubscribe from 2 Feeds"].firstMatch.tap()
    XCTAssertTrue(tile(Feed.alpha).waitForNonExistence(timeout: timeout))
    XCTAssertFalse(tile(Feed.gamma).exists)
    XCTAssertTrue(tile(Feed.beta).exists)
  }
}

private extension XCUIElement {
  func clearAndType(_ text: String) {
    tap()
    if let value = value as? String, !value.isEmpty {
      typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
    }
    typeText(text)
  }
}
