import XCTest

/// Today journey (AUR-48, stories 36–50 and 45): after first run, Today renders the composed
/// layout (hero, sections, cards), pull-to-refresh fetches new stories, the empty state offers Add
/// Feeds and suggests refreshing, and while the first-run refresh still runs Today shows loading
/// with the refresh hint. Recovery is a pull, never a relaunch.
///
/// Uses the debug `-PulseTodayFixture` launch argument: Today reads an in-memory library (nothing
/// is written) and a pull "fetches" the fixture stories. The rules themselves are unit-tested in
/// `Tests/TodayPresentationTests`.
@MainActor
final class TodayJourneyTests: XCTestCase {
  // Identifiers mirror `TodayAccessibilityID` (the UI test bundle doesn't link the package).
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let starter = "onboarding.choice.starter"
    static let loading = "today.loading"
    static let refreshHint = "today.refreshHint"
    static let addFeeds = "today.empty.addFeeds"
    static let noFeeds = "today.empty.noFeeds"
    static let hero = "today.hero"
    static func card(_ id: String) -> String { "today.card.\(id)" }
    static func section(_ id: String) -> String { "today.section.\(id)" }
  }

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!

  /// Fresh first run with the Today fixture, skipped: Today is the first screen after onboarding.
  private func launchToday(fixture: String, file: StaticString = #filePath, line: UInt = #line) {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseOnboardingStub", "succeed", "-PulseTodayFixture", fixture,
      "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown", file: file, line: line)
    skip.tap()
    assertShows(ID.home, "Today not shown after onboarding", file: file, line: line)
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func assertShows(_ id: String, _ message: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail(message ?? "\(id) not shown", file: file, line: line)
    }
  }

  private func attachHierarchy() {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Pull-to-refresh on Today's scroll view until `id` shows. The drag starts in the content, below
  /// the (large-title) navigation bar that overlays the scroll view's top ~20%: a drag starting on
  /// the bar doesn't scroll. A synthesized drag on a loaded simulator can still miss, so up to three.
  private func pullToRefresh(until id: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    let screen = element(ID.home)
    for _ in 0..<3 {
      let start = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
      let end = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
      start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
      if element(id).waitForExistence(timeout: timeout) { return }
    }
    attachHierarchy()
    XCTFail(message, file: file, line: line)
  }

  func testTodayRendersTheComposedHeroSectionsAndCards() {
    launchToday(fixture: "stories")
    assertShows(ID.hero)
    XCTAssertTrue(element(ID.hero).label.contains("Fixture story 0"), element(ID.hero).label)
    // Fixture stories 1-2 are within the hour, 3-5 earlier today (or yesterday just after midnight).
    assertShows(ID.section("time:lastHour"))
    assertShows(ID.card("fixture-1"))
    XCTAssertFalse(element(ID.loading).exists)
  }

  func testEmptyTodayOffersAddFeedsAndSuggestsPullToRefreshWhichFetchesStories() {
    launchToday(fixture: "noFeeds")
    assertShows(ID.noFeeds)
    assertShows(ID.addFeeds)
    assertShows(ID.refreshHint)
    XCTAssertTrue(element(ID.refreshHint).label.contains("Pull down"), element(ID.refreshHint).label)

    pullToRefresh(until: ID.hero, "pull-to-refresh didn't bring in the stories")
    XCTAssertFalse(element(ID.noFeeds).exists)
  }

  func testAddFeedsOpensTheWaysToAddFeeds() {
    launchToday(fixture: "noFeeds")
    assertShows(ID.addFeeds)
    element(ID.addFeeds).tap()
    assertShows(ID.starter, "Add Feeds didn't offer the starter picks")
    // Skip closes it, back on Today (still empty: the fixture library has no feeds).
    app.buttons[ID.skip].tap()
    assertShows(ID.noFeeds)
  }

  func testLoadingWhileTheFirstRunRefreshRunsThenAPullRecovers() {
    launchToday(fixture: "loading")
    assertShows(ID.loading, "no loading state while the first-run refresh runs")
    assertShows(ID.refreshHint)
    XCTAssertFalse(element(ID.addFeeds).exists, "empty state shown while still loading")

    pullToRefresh(until: ID.hero, "pull-to-refresh didn't recover from loading")
    XCTAssertFalse(element(ID.loading).exists)
  }
}
