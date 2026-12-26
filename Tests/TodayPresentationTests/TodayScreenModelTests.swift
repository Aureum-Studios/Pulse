import Foundation
import Testing
import TodayComposer
@testable import TodayPresentation

/// The Today screen's model (AUR-48): library → `TodayComposer` → `TodayScrollSession` → what the
/// screen shows, plus pull-to-refresh and the new-stories pill.
@MainActor
struct TodayScreenModelTests {
  private func makeModel(
    _ library: any TodayLibraryProviding, clock: TestClock = TestClock(Fixture.now),
    activity: TodayRefreshActivity = TodayRefreshActivity(),
    refresh: @escaping @MainActor () async -> TodayRefreshOutcome = { .succeeded }
  ) -> TodayScreenModel {
    TodayScreenModel(
      library: library, clock: clock, calendar: Fixture.utc, libraryAdditionsRefresh: activity, refresh: refresh)
  }

  private func composed(_ inputs: TodayInputs, at now: Date = Fixture.now) -> TodayLayout {
    TodayComposer.compose(inputs.library, settings: inputs.settings, now: now, calendar: Fixture.utc)
  }

  // MARK: Tracer bullet: composer output through the model

  @Test func showsTheComposedLayoutAfterTheFirstRead() async {
    let model = makeModel(FakeTodayLibrary(Fixture.stories))
    #expect(model.content == .loading)

    await model.reload()

    let expected = composed(Fixture.stories)
    #expect(model.content == .layout(expected))
    #expect(expected.hero?.itemID == "a")
    #expect(!expected.sections.isEmpty)
  }

  /// Sectioning and window come from the library's settings; read stories follow Today's own
  /// unread-only setting (PQ1), whatever the library says.
  @Test func readsWithTheLibrarysSettingsButTodaysUnreadOnly() async {
    var inputs = Fixture.stories
    inputs.settings = TodaySettings(sectioning: .folder, includeRead: true)
    inputs.library.items.append(Fixture.item("read", minutesAgo: 2, unread: false))
    let model = makeModel(FakeTodayLibrary(inputs))
    await model.reload()

    var expected = inputs.settings
    expected.includeRead = false
    #expect(model.content == .layout(
      TodayComposer.compose(inputs.library, settings: expected, now: Fixture.now, calendar: Fixture.utc)))
  }

  // MARK: Empty states: add-feed paths and the refresh hint

  private func emptyContent(_ inputs: TodayInputs) async -> TodayEmptyContent? {
    let model = makeModel(FakeTodayLibrary(inputs))
    await model.reload()
    guard case .empty(let empty) = model.content else {
      Issue.record("expected an empty state, got \(model.content)")
      return nil
    }
    return empty
  }

  @Test func noFeedsOffersAddFeedsAndTheRefreshHint() async throws {
    let empty = try #require(await emptyContent(Fixture.noFeeds))
    #expect(empty.kind == .noFeeds)
    #expect(empty.actions == [.addFeeds])
    #expect(empty.refreshHint == TodayCopy.refreshHint)
  }

  @Test func noItemsOffersAddFeedsAndTheRefreshHint() async throws {
    let empty = try #require(await emptyContent(Fixture.noItems))
    #expect(empty.kind == .noItems)
    #expect(empty.actions == [.addFeeds])
    #expect(empty.refreshHint == TodayCopy.refreshHint)
  }

  @Test func allCaughtUpOnlySuggestsRefreshing() async throws {
    let empty = try #require(await emptyContent(Fixture.allRead))
    #expect(empty.kind == .allCaughtUp)
    #expect(empty.actions.isEmpty)
    #expect(empty.refreshHint == TodayCopy.refreshHint)
  }

  @Test func everyEmptyStateHasItsOwnTitleAndMessage() {
    let kinds: [TodayEmptyState] = [.noFeeds, .noItems, .allCaughtUp]
    let contents = kinds.map(TodayEmptyContent.init)
    #expect(Set(contents.map(\.title)).count == 3)
    #expect(Set(contents.map(\.message)).count == 3)
    #expect(contents.allSatisfy { !$0.title.isEmpty && !$0.message.isEmpty })
    for content in contents {
      #expect(content.title == TodayCopy.emptyTitle(content.kind))
      #expect(content.message == TodayCopy.emptyMessage(content.kind))
    }
  }

  // MARK: First-run refresh (AUR-74): loading, not empty, while it runs

  @Test func showsLoadingWhileTheFirstRunRefreshRunsAndNothingArrivedYet() async throws {
    let library = FakeTodayLibrary(Fixture.noItems)
    let activity = TodayRefreshActivity()
    let model = makeModel(library, activity: activity)
    let gate = AsyncGate()

    let refresh = Task { await activity.run { await gate.wait() } }
    await waitUntil { activity.isRunning }
    await model.reload()
    #expect(model.content == .loading)
    #expect(model.loadingHint == TodayCopy.refreshHint)

    // Stories land mid-refresh: shown as soon as Today reads them.
    library.inputs = Fixture.stories
    await model.reload()
    #expect(model.content == .layout(composed(Fixture.stories)))

    gate.open()
    await refresh.value
    #expect(!activity.isRunning)
  }

  @Test func showsTheEmptyStateOnceTheFirstRunRefreshEndsWithNothing() async {
    let activity = TodayRefreshActivity()
    let model = makeModel(FakeTodayLibrary(Fixture.noItems), activity: activity)
    await activity.run { await model.reload() }
    #expect(model.content == .empty(TodayEmptyContent(.noItems)))
  }

  @Test func activityCountsOverlappingRuns() async {
    let activity = TodayRefreshActivity()
    let first = AsyncGate()
    let second = AsyncGate()
    let a = Task { await activity.run { await first.wait() } }
    let b = Task { await activity.run { await second.wait() } }
    await waitUntil { first.isWaiting && second.isWaiting }
    first.open()
    await a.value
    #expect(activity.isRunning)
    second.open()
    await b.value
    #expect(!activity.isRunning)
  }

  @Test func trackMarksRunningBeforeItsTaskStarts() async {
    // The app starts the first-run refresh as onboarding dismisses; Today, appearing in the same
    // update, must already see it running rather than flash an empty state.
    let activity = TodayRefreshActivity()
    let gate = AsyncGate()
    let task = activity.track { await gate.wait() }
    #expect(activity.isRunning)
    await waitUntil { gate.isWaiting }
    gate.open()
    await task.value
    #expect(!activity.isRunning)
  }

  // MARK: Pull-to-refresh

  @Test func pullRefreshesThenShowsWhatArrived() async {
    let library = FakeTodayLibrary(Fixture.noFeeds)
    var refreshes = 0
    let model = makeModel(library) {
      refreshes += 1
      library.inputs = Fixture.stories
      return .succeeded
    }
    await model.reload()
    #expect(model.content == .empty(TodayEmptyContent(.noFeeds)))

    await model.pullToRefresh()

    #expect(refreshes == 1)
    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func pullAtTheTopAppliesTheNewLayoutWithoutAPill() async {
    let library = FakeTodayLibrary(Fixture.stories)
    let model = makeModel(library) {
      var inputs = Fixture.stories
      inputs.library.items.append(Fixture.item("new", minutesAgo: 1, seenMinutesAgo: 0))
      library.inputs = inputs
      return .succeeded
    }
    await model.reload()
    await model.pullToRefresh()
    #expect(model.newStories == nil)
    guard case .layout(let layout) = model.content else {
      Issue.record("expected a layout")
      return
    }
    #expect(layout.orderedItemIDs.contains("new"))
  }

  // MARK: New-stories affordance (AUR-31 session)

  /// Today read once, scrolled down, then a story arrives (stored after that read) and Today reads again.
  private func scrolledModelWithNewStory() async -> (TodayScreenModel, FakeTodayLibrary, TestClock) {
    let library = FakeTodayLibrary(Fixture.stories)
    let clock = TestClock(Fixture.now)
    let model = makeModel(library, clock: clock)
    await model.reload()
    model.isAtTop = false
    var inputs = Fixture.stories
    inputs.library.items.append(Fixture.item("new", minutesAgo: 1, seenMinutesAgo: -0.5))
    library.inputs = inputs
    clock.advance(by: 60)
    await model.reload()
    return (model, library, clock)
  }

  @Test func scrolledAwayKeepsTheScreenStillAndShowsThePill() async {
    let (model, _, _) = await scrolledModelWithNewStory()
    #expect(model.content == .layout(composed(Fixture.stories)))
    #expect(model.newStories?.itemIDs == ["new"])
    #expect(model.newStories?.count == 1)
  }

  @Test func tappingThePillShowsTheNewStories() async {
    let (model, library, clock) = await scrolledModelWithNewStory()
    model.showNewStories()
    #expect(model.newStories == nil)
    #expect(model.content == .layout(composed(library.inputs, at: clock.now)))
  }

  @Test func scrolledAwayTwiceStillHoldsTheNewStories() async {
    // The scroll tracker may report "not at top" again while the reader keeps scrolling.
    let (model, _, _) = await scrolledModelWithNewStory()
    model.isAtTop = false
    #expect(model.newStories?.itemIDs == ["new"])
    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func returningToTheTopShowsTheNewStories() async {
    let (model, library, clock) = await scrolledModelWithNewStory()
    model.isAtTop = true
    #expect(model.newStories == nil)
    #expect(model.content == .layout(composed(library.inputs, at: clock.now)))
  }

  @Test func newStoriesCopyCountsTheStories() {
    // With no catalog (tests) the source default is the `other` form; the app's String Catalog
    // supplies "1 new story" (TodayStringCatalogTests.pluralsReadNaturallyInEnglish).
    #expect(TodayCopy.newStories(3) == "3 new stories")
    #expect(TodayCopy.moreInSection(4) == "+4 more in Following")
  }

  // MARK: Read failures: recover in place, never by relaunching

  @Test func aFirstReadFailureOffersTryAgainWhichRecovers() async {
    let library = FakeTodayLibrary(Fixture.stories)
    library.failing = true
    let model = makeModel(library)
    await model.reload()
    #expect(model.content == .failed)

    library.failing = false
    await model.reload()
    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func aLaterReadFailureKeepsTheLastLayout() async {
    let library = FakeTodayLibrary(Fixture.stories)
    let model = makeModel(library)
    await model.reload()
    library.failing = true
    await model.reload()
    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func aSlowerOlderReadNeverReplacesANewerOne() async {
    let library = GatedTodayLibrary()
    let model = makeModel(library)
    let older = Task { await model.reload() }
    await waitUntil { library.waitingCount == 1 }
    let newer = Task { await model.reload() }
    await waitUntil { library.waitingCount == 2 }

    library.release(1, with: Fixture.stories)
    await newer.value
    library.release(0, with: Fixture.noFeeds)
    await older.value

    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func anOlderReadThatFailsWhileANewerOneIsPendingKeepsLoading() async {
    let library = GatedTodayLibrary()
    let model = makeModel(library)
    let older = Task { await model.reload() }
    await waitUntil { library.waitingCount == 1 }
    let newer = Task { await model.reload() }
    await waitUntil { library.waitingCount == 2 }

    library.fail(0)
    await older.value
    #expect(model.content == .loading)

    library.release(0, with: Fixture.stories)
    await newer.value
    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func anOlderSuccessfulReadStillShowsWhenTheNewerOneFails() async {
    // First load: the newer read fails, the older one brought the library. Show it, not `.failed`.
    let library = GatedTodayLibrary()
    let model = makeModel(library)
    let older = Task { await model.reload() }
    await waitUntil { library.waitingCount == 1 }
    let newer = Task { await model.reload() }
    await waitUntil { library.waitingCount == 2 }

    library.fail(1)
    await newer.value
    library.release(0, with: Fixture.stories)
    await older.value

    #expect(model.content == .layout(composed(Fixture.stories)))
  }

  @Test func anOlderReadNeverReplacesANewerOneThatAlreadyApplied() async {
    let library = GatedTodayLibrary()
    let model = makeModel(library)
    let older = Task { await model.reload() }
    await waitUntil { library.waitingCount == 1 }
    let newer = Task { await model.reload() }
    await waitUntil { library.waitingCount == 2 }
    let newest = Task { await model.reload() }
    await waitUntil { library.waitingCount == 3 }

    library.release(1, with: Fixture.stories)  // the middle read applies first
    await newer.value
    library.fail(1)  // the newest read fails
    await newest.value
    library.release(0, with: Fixture.noFeeds)  // the oldest read is older than what applied
    await older.value

    #expect(model.content == .layout(composed(Fixture.stories)))
  }
}

/// Holds a task until `open()`.
@MainActor
final class AsyncGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var isOpen = false
  var isWaiting: Bool { continuation != nil }

  func wait() async {
    if isOpen { return }
    await withCheckedContinuation { continuation = $0 }
  }

  func open() {
    isOpen = true
    continuation?.resume()
    continuation = nil
  }
}

/// Yields until `condition` holds (bounded, so a broken test fails instead of hanging).
@MainActor
func waitUntil(_ condition: () -> Bool) async {
  for _ in 0..<10_000 where !condition() {
    await Task.yield()
  }
  #expect(condition())
}
