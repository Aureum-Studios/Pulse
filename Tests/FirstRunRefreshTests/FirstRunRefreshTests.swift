import SyncAvailability
import Testing
@testable import FirstRunRefresh

// AUR-74 / AUR-79: when first run ends, refresh once if the library has feeds at that moment.
// The rule over a fake library read and a counting refresh; the SwiftData integration cases
// (subscribe / OPML leave items, joining a pass in flight) are FirstRunRefreshTests in
// OnboardingLibraryTests (Apple only).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FirstRunRefreshRuleTests {
  private func make(_ presence: FakePresence, _ refresh: RecordingRefresh = RecordingRefresh())
    -> FirstRunRefresh
  {
    FirstRunRefresh(presence: presence, refreshLibrary: { await refresh.run() })
  }

  /// Ends first run and waits for the pass it started.
  private func end(_ firstRun: FirstRunRefresh) async {
    firstRun.firstRunDidEnd()
    await firstRun.pass?.value
  }

  @Test func libraryWithFeedsRefreshesOnce() async {
    let refresh = RecordingRefresh()
    let firstRun = make(FakePresence(hasFeeds: true), refresh)
    await end(firstRun)
    #expect(refresh.calls == 1)
  }

  /// PQ1: first run ending with an empty library (nothing added, nothing synced) runs nothing.
  @Test func emptyLibraryEndRunsNoRefresh() async {
    let presence = FakePresence(hasFeeds: false)
    let refresh = RecordingRefresh()
    let firstRun = make(presence, refresh)
    await end(firstRun)
    #expect(refresh.calls == 0)
    #expect(presence.reads == 1)
  }

  /// The library is read when first run ends, not when the refresh is built.
  @Test func libraryIsReadWhenFirstRunEnds() async {
    let presence = FakePresence(hasFeeds: true)
    let refresh = RecordingRefresh()
    let firstRun = make(presence, refresh)
    presence.hasFeeds = false
    #expect(presence.reads == 0)
    await end(firstRun)
    #expect(refresh.calls == 0)
  }

  /// One refresh per first run: a later end doesn't refresh again.
  @Test func secondEndAfterRefreshRunsNoSecondRefresh() async {
    let refresh = RecordingRefresh()
    let firstRun = make(FakePresence(hasFeeds: true), refresh)
    await end(firstRun)
    await end(firstRun)
    #expect(refresh.calls == 1)
  }

  /// An end over an empty library doesn't use up the one refresh.
  @Test func emptyEndThenEndWithFeedsRefreshesOnce() async {
    let presence = FakePresence(hasFeeds: false)
    let refresh = RecordingRefresh()
    let firstRun = make(presence, refresh)
    await end(firstRun)
    presence.hasFeeds = true
    await end(firstRun)
    #expect(refresh.calls == 1)
  }

  /// A2 / PQ3: when the library can't be read, first run still refreshes, once: a wrong "has
  /// feeds" costs at most one pass, a wrong "empty" leaves the first home without items.
  @Test func failedLibraryReadStillRefreshesOnce() async {
    let refresh = RecordingRefresh()
    let firstRun = make(FakePresence(hasFeeds: false, fails: true), refresh)
    await end(firstRun)
    await end(firstRun)
    #expect(refresh.calls == 1)
  }

  /// The once-only flag is taken before the refresh is awaited: a second end while the first
  /// refresh is still running doesn't start another one.
  @Test func secondEndDuringInFlightRefreshRunsNoSecondRefresh() async {
    let refresh = RecordingRefresh(parksFirst: true)
    let firstRun = make(FakePresence(hasFeeds: true), refresh)
    firstRun.firstRunDidEnd()
    let first = firstRun.pass
    await refresh.untilRunning()
    await end(firstRun)
    refresh.release()
    await first?.value
    #expect(refresh.calls == 1)
  }

  /// The pass first run started is kept, so it can be awaited (the app's composition and these
  /// tests); nothing runs before first run ends.
  @Test func endKeepsThePassItStarted() async throws {
    let refresh = RecordingRefresh()
    let firstRun = make(FakePresence(hasFeeds: true), refresh)
    #expect(firstRun.pass == nil)
    firstRun.firstRunDidEnd()
    let pass = try #require(firstRun.pass)
    await pass.value
    #expect(refresh.calls == 1)
  }
}
