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
    #expect(!RefreshTrigger.feedsAdded.isUserInitiated)
  }

  /// Only the library-addition triggers (first run; Add Feed / OPML import, AUR-51) catch up
  /// library additions after sharing a batch.
  @Test func onlyLibraryAdditionTriggersCatchUpLibraryAdditions() {
    #expect(RefreshTrigger.firstRunFinished.catchesUpLibraryAdditions)
    #expect(RefreshTrigger.feedsAdded.catchesUpLibraryAdditions)
    for trigger in [RefreshTrigger.launch, .pullToRefresh, .backgroundTask, .macTimer, .retryNow(feedID: "a")] {
      #expect(!trigger.catchesUpLibraryAdditions, "\(trigger)")
    }
  }

  /// First run started the batch itself and a feed lands while it runs (e.g. a skipped load's
  /// subscribe finishing): the catch-up fetches it too, with one more step for it only.
  @Test func batchFirstRunStartedStillCatchesUpAFeedAddedMidBatch() async {
    let library = LockedBox(feeds("a"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("late") }
    await r.releaseAll()
    let report = await firstRun.value
    #expect(report.succeeded == ["a", "late"])
    #expect(await r.calls == ["a", "late"])
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.firstRunFinished, .firstRunFinished])
    #expect(reports.map(\.succeeded) == [["a"], ["late"]])
  }

  /// The joined report keeps both sides' outcomes (reviewer r1 draft): the batch's failure and
  /// backoff skip stay, the catch-up's failure is added, and nothing is both failed and skipped.
  @Test func joinedReportKeepsBatchAndCatchUpOutcomes() async {
    let store = FakeHealthStore()
    var h = FeedHealth()
    FeedHealthTracker().recordFailure(&h, .timeout, at: t0)
    store.setHealth(h, for: "skip")
    let library = LockedBox(feeds("bad", "skip"))
    let r = FakeFeedRefresher(failing: ["bad", "newBad"], gated: true)
    let c = makeCoordinator(r, library: library, store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("newBad") }
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    _ = await launch.value
    let report = await firstRun.value
    #expect(Set(report.failed.keys) == ["bad", "newBad"])
    #expect(report.skippedForBackoff == ["skip"])
    #expect(report.skippedForBackoff.isDisjoint(with: report.failed.keys))
    #expect(await r.calls == ["bad", "newBad"])
  }

  /// A pull that joins a first-run batch re-attempts the feed it skipped for backoff, and first
  /// run doesn't fetch it (a skipped feed counts as covered). One shared merge rule for both.
  @Test func pullJoiningAFirstRunBatchCatchesUpTheBackoffFeedFirstRunSkipped() async {
    let store = FakeHealthStore()
    var h = FeedHealth()
    FeedHealthTracker().recordFailure(&h, .timeout, at: t0)
    store.setHealth(h, for: "skip")
    let r = FakeFeedRefresher(gated: true)
    let c = makeCoordinator(r, library: LockedBox(feeds("a", "skip")), store: store)
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    let firstRunReport = await firstRun.value
    let pullReport = await pull.value
    #expect(firstRunReport.succeeded == ["a"])
    #expect(firstRunReport.skippedForBackoff == ["skip"])
    #expect(pullReport.succeeded == ["a", "skip"])
    #expect(pullReport.skippedForBackoff.isEmpty)
    #expect(await r.calls == ["a", "skip"])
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

  // MARK: AUR-75 step ownership: each feed's post-refresh step runs exactly once

  /// The launch task that started the batch is cancelled after first run joined it. The batch
  /// goes on for first run and runs its own step (AUR-75: a batch is cancelled only when every
  /// caller left); first run's catch-up of the new feed runs one more step for that feed only.
  @Test func batchWhoseStarterIsCancelledStillRunsItsStepOnceAndTheCatchUpRunsItsOwn() async {
    let library = LockedBox(feeds("old"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)

    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("new") }
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    launch.cancel()
    #expect(await launch.value.wasCancelled)
    #expect(await eventually { await c.batchWaiterCount == 1 })
    await r.releaseAll()

    let report = await firstRun.value
    #expect(report.succeeded == ["old", "new"] && !report.wasCancelled)
    #expect(await r.calls == ["old", "new"])
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.count == 2)
    #expect(reports.map(\.trigger) == [.launch, .firstRunFinished])
    #expect(reports.map(\.succeeded) == [["old"], ["new"]])
  }

  /// First run's catch-up joins a Retry Now's fetch of the new feed and that Retry Now is
  /// cancelled: first run inherits the step (AUR-75) and runs it once, for that feed.
  @Test func catchUpThatJoinsACancelledRetryNowInheritsTheStepOnce() async {
    let library = LockedBox(feeds("old"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)

    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("new") }
    let retry = Task { await c.refresh(.retryNow(feedID: "new")) }
    #expect(await eventually { await r.waitingCount == 2 })
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.release("old")
    #expect(await launch.value.succeeded == ["old"])
    #expect(await eventually { await c.fetchWaiterCount("new") == 2 })
    retry.cancel()
    #expect(await retry.value.wasCancelled)
    #expect(await eventually { await c.fetchWaiterCount("new") == 1 })
    await r.releaseAll()

    let report = await firstRun.value
    #expect(report.succeeded == ["old", "new"] && !report.wasCancelled)
    #expect(await r.calls == ["old", "new"])
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .firstRunFinished])
    #expect(reports.map(\.succeeded) == [["old"], ["new"]])
  }

  /// First run's catch-up joins a Retry Now's fetch that completes normally: the Retry Now owns
  /// the step, so first run runs none (no double step for the new feed).
  @Test func catchUpThatJoinsALiveRetryNowLeavesTheStepToIt() async {
    let library = LockedBox(feeds("old"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)

    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("new") }
    let retry = Task { await c.refresh(.retryNow(feedID: "new")) }
    #expect(await eventually { await r.waitingCount == 2 })
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.release("old")
    _ = await launch.value
    #expect(await eventually { await c.fetchWaiterCount("new") == 2 })
    await r.releaseAll()

    #expect(await retry.value.succeeded == ["new"])
    #expect(await firstRun.value.succeeded == ["old", "new"])
    #expect(await r.calls == ["old", "new"])
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .retryNow(feedID: "new")])
    #expect(reports.map(\.succeeded) == [["old"], ["new"]])
  }

  /// First run is cancelled while its catch-up fetch, which a Retry Now joined, is in flight:
  /// it owes nothing, and the Retry Now inherits the step and runs it once.
  @Test func cancelledFirstRunCatchUpLeavesTheStepToTheJoinedRetryNow() async {
    let library = LockedBox(feeds("old"))
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, library: library, after: after)

    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    library.mutate { $0 += feeds("new") }
    let firstRun = Task { await c.refresh(.firstRunFinished) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.release("old")
    _ = await launch.value
    #expect(await eventually { await r.waitingCount == 1 })  // first run started "new"
    let retry = Task { await c.refresh(.retryNow(feedID: "new")) }
    #expect(await eventually { await c.fetchWaiterCount("new") == 2 })
    firstRun.cancel()
    #expect(await firstRun.value.wasCancelled)
    #expect(await eventually { await c.fetchWaiterCount("new") == 1 })
    await r.releaseAll()

    let retried = await retry.value
    #expect(retried.succeeded == ["new"] && !retried.wasCancelled)
    #expect(await r.calls == ["old", "new"])
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .retryNow(feedID: "new")])
    #expect(reports.map(\.succeeded) == [["old"], ["new"]])
  }
}
