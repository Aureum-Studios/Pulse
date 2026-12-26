import XCTest

/// Today journey (AUR-48, stories 36–50 and 45): after first run, Today renders the composed
/// layout (hero, sections, cards), pull-to-refresh fetches new stories, the empty state offers Add
/// Feeds and suggests refreshing, and while the first-run refresh still runs Today shows loading
/// with the refresh hint. Recovery is a pull, never a relaunch. Also: new stories wait behind the
/// pill while scrolled down; a failed pull shows a banner with Try Again; Settings → Today "Show
/// only unread" hides or shows read stories.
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
    static let newStories = "today.newStories"
    static let refreshFailed = "today.refreshFailed"
    static let refreshFailedMessage = "today.refreshFailed.message"
    static let refreshFailedTryAgain = "today.refreshFailed.tryAgain"
    static let unreadOnly = "settings.today.unreadOnly"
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
      "-PulseResetTodaySettings",
      "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown", file: file, line: line)
    waitForHittable(skip, "Skip not hittable", file: file, line: line)
    skip.tap()
    // On a loaded simulator a synthesized tap can be dropped while onboarding settles (the
    // hierarchy still showed onboarding); tap once more if Skip is still there, and say so.
    if !element(ID.home).waitForExistence(timeout: timeout), skip.exists, skip.isHittable {
      let note = "launchToday: Skip tapped again (the first tap didn't land)"
      print(note)
      XCTContext.runActivity(named: note) { _ in }
      skip.tap()
    }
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

  /// Waits until `element` can be tapped (exists, on screen, not covered).
  private func waitForHittable(
    _ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
    if XCTWaiter().wait(for: [hittable], timeout: timeout) != .completed {
      attachHierarchy()
      XCTFail(message, file: file, line: line)
    }
  }

  /// Waits until `id` is gone.
  private func waitForGone(_ id: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element(id))
    if XCTWaiter().wait(for: [gone], timeout: timeout) != .completed {
      attachHierarchy()
      XCTFail(message, file: file, line: line)
    }
  }

  /// Any element whose label contains `text` (cards combine their texts into one label).
  private func anyLabel(containing text: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  /// Waits until `id`'s label contains `text`.
  private func waitForLabel(
    _ id: String, containing text: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let labelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element(id))
    if XCTWaiter().wait(for: [labelled], timeout: timeout) != .completed {
      attachHierarchy()
      XCTFail("\(id) never read \"\(text)\" (label: \"\(element(id).label)\")", file: file, line: line)
    }
  }

  /// Pull-to-refresh on Today's scroll view until `id` shows. Waits for `anchor` to be hittable
  /// (resolved content), then drags from the higher of the anchor's center and just below the
  /// navigation bar (never on the large-title bar that overlays the scroll view's top, where a drag
  /// doesn't scroll; an empty state's hint sits low, too short a pull) to near the bottom. A
  /// synthesized drag on a loaded simulator can still miss, so up to three; the attempt count is
  /// logged either way.
  private func pullToRefresh(
    from anchor: String, until id: String, _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let screen = element(ID.home)
    for attempt in 1...3 {
      let start = element(anchor)
      waitForHittable(start, "\(anchor) not hittable to pull from", file: file, line: line)
      let bar = app.navigationBars.firstMatch
      let startY = bar.exists ? min(start.frame.midY, bar.frame.maxY + 24) : start.frame.midY
      let origin = app.coordinate(withNormalizedOffset: .zero)
      origin.withOffset(CGVector(dx: screen.frame.midX, dy: startY))
        .press(
          forDuration: 0.2, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
          withVelocity: .slow, thenHoldForDuration: 0.5)
      if element(id).waitForExistence(timeout: timeout) {
        logPullAttempts(attempt, until: id)
        return
      }
    }
    logPullAttempts(3, until: id)
    attachHierarchy()
    XCTFail(message, file: file, line: line)
  }

  private func logPullAttempts(_ attempts: Int, until id: String) {
    let note = "pullToRefresh attempts=\(attempts) until=\(id)"
    print(note)
    XCTContext.runActivity(named: note) { _ in }
  }

  /// iPhone tab bar (`ShellTab` order; labels pinned to English by the launch arguments).
  private func openTab(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
    let tab = app.tabBars.firstMatch.buttons[label]
    waitForHittable(tab, "\(label) tab not hittable", file: file, line: line)
    tab.tap()
  }

  /// Settings → Today → "Show only unread", flipped from `from` (switch values "1" on, "0" off).
  private func flipUnreadOnly(from: String, file: StaticString = #filePath, line: UInt = #line) {
    openTab("Settings", file: file, line: line)
    let toggle = app.switches[ID.unreadOnly]
    waitForHittable(toggle, "Settings → Today has no Show only unread toggle", file: file, line: line)
    XCTAssertEqual(toggle.value as? String, from, "Show only unread", file: file, line: line)
    // Tap the switch itself (trailing edge): tapping the row's label doesn't flip a Form toggle.
    toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let flipped = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", from == "1" ? "0" : "1"), object: toggle)
    if XCTWaiter().wait(for: [flipped], timeout: timeout) != .completed {
      attachHierarchy()
      XCTFail("Show only unread didn't flip from \(from)", file: file, line: line)
    }
    openTab("Today", file: file, line: line)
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

    pullToRefresh(from: ID.refreshHint, until: ID.hero, "pull-to-refresh didn't bring in the stories")
    XCTAssertFalse(element(ID.noFeeds).exists)
  }

  func testAddFeedsOpensTheWaysToAddFeeds() {
    launchToday(fixture: "noFeeds")
    assertShows(ID.addFeeds)
    waitForHittable(element(ID.addFeeds), "Add Feeds not hittable")
    element(ID.addFeeds).tap()
    assertShows(ID.starter, "Add Feeds didn't offer the starter picks")
    // Skip closes it, back on Today (still empty: the fixture library has no feeds).
    waitForHittable(app.buttons[ID.skip], "Skip not hittable in Add Feeds")
    app.buttons[ID.skip].tap()
    assertShows(ID.noFeeds)
  }

  func testLoadingWhileTheFirstRunRefreshRunsThenAPullRecovers() {
    launchToday(fixture: "loading")
    assertShows(ID.loading, "no loading state while the first-run refresh runs")
    assertShows(ID.refreshHint)
    XCTAssertFalse(element(ID.addFeeds).exists, "empty state shown while still loading")

    pullToRefresh(from: ID.refreshHint, until: ID.hero, "pull-to-refresh didn't recover from loading")
    XCTAssertFalse(element(ID.loading).exists)
  }

  /// A story arrives while the reader is scrolled down: it waits behind the pill and the reader keeps
  /// their place; tapping the pill scrolls to the top and shows it.
  func testNewStoriesWaitBehindThePillWhileScrolledDownThenShowAtTheTop() {
    launchToday(fixture: "arrivals")
    assertShows(ID.hero)
    XCTAssertTrue(element(ID.hero).label.contains("Fixture story 0"), element(ID.hero).label)

    element(ID.home).swipeUp()
    assertShows(ID.newStories, "no new-stories pill after a story arrived while scrolled down")
    let pill = element(ID.newStories)
    XCTAssertTrue(pill.label.contains("1 new story"), pill.label)
    // The reader keeps their place: the visible cards don't move, the arrival isn't shown yet.
    let visible = (1..<20).map { element(ID.card("fixture-\($0)")) }.first { $0.isHittable }
    let before = visible?.frame
    XCTAssertNotNil(before, "no card visible after scrolling down")
    XCTAssertFalse(anyLabel(containing: "Arrival").exists, "the arrival showed while scrolled down")
    sleep(1)
    XCTAssertEqual(visible?.frame, before, "the cards moved while the reader was scrolled down")

    waitForHittable(pill, "the pill isn't tappable")
    pill.tap()
    waitForLabel(ID.hero, containing: "Arrival")
    XCTAssertEqual(element(ID.hero).value as? String, "Unread")
    waitForGone(ID.newStories, "the pill stayed after showing the new stories")
  }

  /// A pull where every feed failed shows the banner over what was there; Try Again pulls again
  /// (no relaunch) and the successful pull clears it.
  func testAFailedPullShowsTheBannerAndTryAgainClearsIt() {
    launchToday(fixture: "refreshFails")
    assertShows(ID.hero)
    XCTAssertFalse(element(ID.refreshFailed).exists, "banner before any pull")

    pullToRefresh(from: ID.hero, until: ID.refreshFailed, "a failed pull showed no banner")
    waitForLabel(ID.refreshFailedMessage, containing: "Couldn’t refresh your feeds")
    XCTAssertTrue(element(ID.hero).exists, "the stories went away with the failed pull")

    let tryAgain = element(ID.refreshFailedTryAgain)
    waitForHittable(tryAgain, "the banner's Try Again isn't tappable")
    XCTAssertEqual(tryAgain.label, "Try Again")
    tryAgain.tap()
    waitForGone(ID.refreshFailed, "a successful Try Again left the banner up")
    XCTAssertTrue(element(ID.hero).exists)
  }

  /// Settings → Today "Show only unread": on by default (read stories hidden), off shows them,
  /// on again hides them.
  func testShowOnlyUnreadInSettingsHidesAndShowsReadStories() {
    launchToday(fixture: "someRead")
    assertShows(ID.hero)
    XCTAssertTrue(element(ID.hero).label.contains("Fixture story 0"), "on by default: \(element(ID.hero).label)")
    XCTAssertFalse(anyLabel(containing: "Read story 0").exists, "a read story showed with Show only unread on")

    flipUnreadOnly(from: "1")
    waitForLabel(ID.hero, containing: "Read story 0")
    XCTAssertEqual(element(ID.hero).value as? String, "Read")

    flipUnreadOnly(from: "0")
    waitForLabel(ID.hero, containing: "Fixture story 0")
    XCTAssertFalse(anyLabel(containing: "Read story 0").exists, "a read story stayed with Show only unread back on")
  }
}
