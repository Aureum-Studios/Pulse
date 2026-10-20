import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

// AUR-74: `.firstRunFinished` refreshes the feeds first run added under the usual rules. It never
// starts a second batch: joining one that predates the new feeds, it fetches only what that batch
// didn't cover.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func makeCoordinator(
  _ refresher: FakeFeedRefresher, library: LockedBox<[RefreshFeed]>,
  store: FakeHealthStore = FakeHealthStore(), after: RecordingAfterRefresh? = nil
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { library.value },
    refresher: refresher,
    healthStore: store,
    classify: { _ in .timeout },
    now: { t0 },
    afterRefresh: after
  )
}

struct FirstRunFinishedTests {
  @Test func isAutomatic() {
    #expect(!RefreshTrigger.firstRunFinished.isUserInitiated)
  }

  @Test func refreshesEveryFeedOnceAndRunsThePostRefreshStep() async {
    let r = FakeFeedRefresher()
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: LockedBox(feeds("a", "b")), after: after)
    let report = await c.refresh(.firstRunFinished)
    #expect(report.trigger == .firstRunFinished)
    #expect(report.succeeded == ["a", "b"])
    #expect(await r.calls.sorted() == ["a", "b"])
    #expect(await after.reports.map(\.trigger) == [.firstRunFinished])
  }

  /// FeedHealth applies: a feed in backoff (e.g. one that sync brought in and that keeps failing)
  /// is skipped, as for any automatic trigger.
  @Test func respectsFeedHealthBackoff() async {
    let store = FakeHealthStore()
    var h = FeedHealth()
    FeedHealthTracker().recordFailure(&h, .timeout, at: t0)
    store.setHealth(h, for: "b")
    let r = FakeFeedRefresher()
    let c = makeCoordinator(r, library: LockedBox(feeds("a", "b")), store: store)
    let report = await c.refresh(.firstRunFinished)
    #expect(report.succeeded == ["a"])
    #expect(report.skippedForBackoff == ["b"])
    #expect(await r.calls == ["a"])
  }

  /// A refresh already in flight is joined, not duplicated: its feeds are fetched once. The feed
  /// first run added after that batch read the library is fetched next, once.
  @Test func joinsARunningBatchAndFetchesOnlyTheFeedsItMissed() async {
    let library = LockedBox(feeds("old"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)

    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("new") }  // first run subscribed a feed meanwhile
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()

    let launchReport = await launch.value
    let firstRunReport = await firstRun.value
    #expect(launchReport.succeeded == ["old"])
    #expect(firstRunReport.trigger == .firstRunFinished)
    #expect(firstRunReport.succeeded == ["old", "new"])
    #expect(await r.calls == ["old", "new"])  // no duplicate fetch of "old"
    // One step for the batch, one for the feed only first run fetched.
    #expect(Set(await after.reports.map(\.succeeded)) == [["old"], ["new"]])
  }

  /// Joining a batch that already covers every feed fetches nothing more.
  @Test func joiningABatchThatCoversEveryFeedFetchesNothingMore() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: LockedBox(feeds("a")), after: after)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    _ = await launch.value
    #expect(await firstRun.value.succeeded == ["a"])
    #expect(await r.calls == ["a"])
    #expect(await after.reports.count == 1)
  }
}
