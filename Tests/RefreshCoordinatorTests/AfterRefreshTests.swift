import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

// AUR-38: once refresh results are written, the coordinator hands the report to one
// post-refresh step (retention, badge, widget hand-off). Test seam: results reach that step.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// Records every report it is handed.
actor RecordingAfterRefresh: RefreshCompletionHandling {
  private(set) var reports: [RefreshReport] = []
  func refreshDidFinish(_ report: RefreshReport) async { reports.append(report) }
}

private func makeCoordinator(
  _ refresher: FakeFeedRefresher, feeds list: [RefreshFeed], after: RecordingAfterRefresh,
  store: FakeHealthStore = FakeHealthStore()
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { list },
    refresher: refresher,
    healthStore: store,
    classify: { _ in .timeout },
    now: { t0 },
    afterRefresh: after
  )
}

/// A store where `id` failed at t0, so it is in backoff until t0 + 15 min. Returns its health.
private func backedOff(_ id: String, in store: FakeHealthStore) -> FeedHealth {
  var h = FeedHealth()
  FeedHealthTracker().recordFailure(&h, .timeout, at: t0)
  store.setHealth(h, for: id)
  return h
}

struct AfterRefreshTests {
  // AUR-71: the batch itself fetches a backed-off feed for a pull (no catch-up, one step).
  @Test func soloPullFetchesBackedOffFeedsInTheBatchAndRunsTheStepOnce() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(FakeFeedRefresher(), feeds: feeds("a", "b"), after: after, store: store)
    _ = await c.refresh(.pullToRefresh)
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.pullToRefresh])
    #expect(reports.map(\.succeeded) == [["a", "b"]])
    #expect(reports.first?.skippedForBackoff.isEmpty == true)
  }

  // AUR-71: a pull that joins an automatic batch catches up the feeds it skipped for backoff and
  // runs the step again with its own report holding only those feeds.
  @Test func pullJoiningAnAutomaticBatchRunsTheStepAgainForTheCaughtUpFeeds() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after, store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    _ = await (launch.value, pull.value)
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .pullToRefresh])
    #expect(reports.map(\.succeeded) == [["a"], ["b"]])
    #expect(reports.first?.skippedForBackoff == ["b"])
    #expect(reports.last?.skippedForBackoff.isEmpty == true)
  }

  // AUR-71: two pulls on one automatic batch share the catch-up fetch, so one extra step.
  @Test func twoPullsJoiningOneAutomaticBatchCatchUpOnceAndRunTheStepOnceForIt() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after, store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull1 = Task { await c.refresh(.pullToRefresh) }
    let pull2 = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 3 })
    await r.releaseFirst()  // "a"; both pulls then catch up "b", which stays gated
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    await r.releaseAll()
    let (_, p1, p2) = await (launch.value, pull1.value, pull2.value)
    #expect(p1.succeeded == ["a", "b"] && p2.succeeded == ["a", "b"])
    #expect(await r.calls.filter { $0 == "b" }.count == 1)
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .pullToRefresh])
    #expect(reports.map(\.succeeded) == [["a"], ["b"]])
  }

  // AUR-71: the AUR-38 guard holds on the catch-up path: a pull cancelled before its catch-up
  // wrote anything skips the step, and the cancelled fetch isn't a failure.
  @Test func pullCancelledDuringCatchUpSkipsTheStep() async {
    let store = FakeHealthStore()
    let before = backedOff("b", in: store)
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after, store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseFirst()  // "a"
    #expect(await launch.value.succeeded == ["a"])
    #expect(await eventually { await r.calls.contains("b") })
    #expect(await eventually { await c.fetchWaiterCount("b") == 1 })
    pull.cancel()
    let report = await pull.value
    #expect(report.wasCancelled && report.trigger == .pullToRefresh)
    #expect(await eventually { await c.finishedFetchCount == 2 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.map(\.trigger) == [.launch])
    #expect(store.health(for: "b") == before)
  }

  // AUR-38 + AUR-71: a batch that started no fetch (every feed in backoff) still runs the step.
  @Test func automaticBatchWithEveryFeedInBackoffStillRunsTheStep() async {
    let store = FakeHealthStore()
    _ = backedOff("a", in: store)
    _ = backedOff("b", in: store)
    let r = FakeFeedRefresher()
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after, store: store)
    _ = await c.refresh(.launch)
    let reports = await after.reports
    #expect(await r.calls.isEmpty)
    #expect(reports.map(\.trigger) == [.launch])
    #expect(reports.first?.skippedForBackoff == ["a", "b"])
    #expect(reports.first?.succeeded.isEmpty == true)
  }

  // AUR-71: a failed catch-up fetch shows up in the pull's own report and in its step.
  @Test func pullCatchUpFailureIsReportedToThePullAndItsStep() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    let r = FakeFeedRefresher(failing: ["b"], gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after, store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    let (_, p) = await (launch.value, pull.value)
    #expect(p.succeeded == ["a"])
    #expect(p.failed == ["b": .timeout])
    #expect(p.skippedForBackoff.isEmpty && !p.wasCancelled)
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .pullToRefresh])
    #expect(reports.last?.failed == ["b": .timeout])
  }

  // AUR-71 edge case: a batch fetch that throws `CancellationError` by itself (nobody cancelled)
  // marks the batch's report cancelled and isn't a failure. A pull that joined it and caught up
  // the backed-off feed keeps that `wasCancelled` (the merged report is still incomplete). The
  // batch's step is skipped by the AUR-38 guard (cancelled, nothing written); the catch-up's runs.
  @Test func pullCatchUpKeepsTheJoinedBatchsSelfCancelledFetch() async {
    let store = FakeHealthStore()
    let bHealth = backedOff("b", in: store)
    let gate = Gate()
    let after = RecordingAfterRefresh()
    let c = RefreshCoordinator(
      feeds: { feeds("a", "b") },
      refresher: SelfCancellingRefresher(cancelling: "a", gate: gate),
      healthStore: store,
      classify: { _ in .timeout },
      now: { t0 },
      afterRefresh: after
    )
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await gate.waiting == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await gate.open()
    let (l, p) = await (launch.value, pull.value)
    #expect(l.wasCancelled && l.succeeded.isEmpty && l.failed.isEmpty)
    #expect(p.wasCancelled && p.trigger == .pullToRefresh)
    #expect(p.succeeded == ["b"] && p.failed.isEmpty && p.skippedForBackoff.isEmpty)
    #expect(store.health(for: "a") == FeedHealth())
    #expect(store.health(for: "b") != bHealth && store.health(for: "b").isHealthy)
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.pullToRefresh])
    #expect(reports.first?.succeeded == ["b"] && reports.first?.wasCancelled == false)
  }

  // AUR-75: the pull that started the catch-up fetch is cancelled while another pull waits on
  // it. The surviving pull inherits the step, which runs exactly once with the written feed.
  @Test func cancelledPullThatStartedTheCatchUpLeavesTheStepToTheSurvivingPull() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let list = HeldFeedList(feeds("a", "b"), holdingFromCall: 3)
    let c = RefreshCoordinator(
      feeds: { await list.get() },
      refresher: r,
      healthStore: store,
      classify: { _ in .timeout },
      now: { t0 },
      afterRefresh: after
    )
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull1 = Task { await Caller.$name.withValue("pull1") { await c.refresh(.pullToRefresh) } }
    let pull2 = Task { await Caller.$name.withValue("pull2") { await c.refresh(.pullToRefresh) } }
    #expect(await eventually { await c.batchWaiterCount == 3 })
    await r.releaseFirst()  // "a"; the first pull to catch up starts "b", the other is held
    #expect(await launch.value.succeeded == ["a"])
    #expect(await eventually { await list.callers.count == 3 })
    #expect(await eventually { await c.fetchWaiterCount("b") == 1 })
    let starterName = await list.callers[1]
    let (starter, joiner) = starterName == "pull1" ? (pull1, pull2) : (pull2, pull1)
    await list.release()
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    starter.cancel()
    #expect(await starter.value.wasCancelled)
    await r.releaseAll()
    let joined = await joiner.value
    #expect(joined.succeeded == ["a", "b"] && !joined.wasCancelled)
    #expect(await r.calls.filter { $0 == "b" }.count == 1)
    #expect(await eventually { await after.reports.count == 2 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.launch, .pullToRefresh])
    #expect(reports.map(\.succeeded) == [["a"], ["b"]])
  }

  // AUR-75: same for Retry Now: the starter is cancelled, the joined Retry Now runs the step once.
  @Test func cancelledRetryNowThatStartedTheFetchLeavesTheStepToTheSurvivingRetry() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after)
    let first = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    first.cancel()
    #expect(await first.value.wasCancelled)
    await r.releaseAll()
    let retried = await second.value
    #expect(retried.succeeded == ["b"] && !retried.wasCancelled)
    #expect(await r.calls == ["b"])
    #expect(await eventually { await after.reports.count == 1 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.retryNow(feedID: "b")])
    #expect(reports.map(\.succeeded) == [["b"]])
  }

  // AUR-75 keeps the AUR-38 guard: a shared fetch every caller cancelled wrote nothing, so no
  // caller inherits a step.
  @Test func sharedRetryNowFetchCancelledByEveryCallerSkipsTheStep() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after)
    let first = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    first.cancel()
    #expect(await first.value.wasCancelled)
    second.cancel()
    #expect(await second.value.wasCancelled)
    #expect(await eventually { await c.finishedFetchCount == 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.isEmpty)
  }

  // AUR-75 note (1): a cancelled batch that started a feed's fetch leaves the step to a Retry Now
  // that joined it; the batch itself wrote nothing, so it skips its own step (AUR-38).
  @Test func cancelledBatchThatStartedTheFetchLeavesTheStepToTheJoinedRetryNow() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a"), after: after)
    let batch = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await r.waitingCount == 1 })
    let retry = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await c.fetchWaiterCount("a") == 2 })
    batch.cancel()
    #expect(await batch.value.wasCancelled)
    #expect(await eventually { await c.fetchWaiterCount("a") == 1 })
    await r.releaseAll()
    let retried = await retry.value
    #expect(retried.succeeded == ["a"] && !retried.wasCancelled)
    #expect(await eventually { await after.reports.count == 1 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.retryNow(feedID: "a")])
    #expect(reports.map(\.succeeded) == [["a"]])
  }

  // AUR-75: with several survivors, exactly one inherits the cancelled starter's step.
  @Test func cancelledRetryNowStarterWithTwoSurvivingRetriesRunsTheStepOnce() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after)
    let first = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    let third = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 3 })
    first.cancel()
    #expect(await first.value.wasCancelled)
    await r.releaseAll()
    let (s2, s3) = await (second.value, third.value)
    #expect(s2.succeeded == ["b"] && s3.succeeded == ["b"])
    #expect(await r.calls == ["b"])
    #expect(await eventually { await after.reports.count >= 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.map(\.succeeded) == [["b"]])
  }

  // AUR-75: only the starter leaving hands its step on; a cancelled joiner doesn't, so the
  // surviving starter alone runs it.
  @Test func cancelledJoinerLeavesTheStepWithTheSurvivingStarter() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after)
    let first = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    let third = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 3 })
    second.cancel()
    #expect(await second.value.wasCancelled)
    await r.releaseAll()
    let (s1, s3) = await (first.value, third.value)
    #expect(s1.succeeded == ["b"] && s3.succeeded == ["b"])
    #expect(await eventually { await after.reports.count >= 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.map(\.succeeded) == [["b"]])
  }

  // AUR-75: a cancelled caller owes no step for a fetch it left, so a cancelled pull whose
  // catch-up started "b" (inherited by a Retry Now) and joined "c" (owned by another Retry Now)
  // runs no step of its own: each written feed reaches the step once, through its owner.
  @Test func cancelledPullOwesNoStepForItsCatchUpFetches() async {
    let store = FakeHealthStore()
    _ = backedOff("b", in: store)
    _ = backedOff("c", in: store)
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b", "c"), after: after, store: store)
    let retryC = Task { await c.refresh(.retryNow(feedID: "c")) }
    #expect(await eventually { await r.waitingCount == 1 })
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 2 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.release("a")
    #expect(await launch.value.succeeded == ["a"])
    // The pull's catch-up starts "b" and joins the Retry Now's "c".
    #expect(await eventually { await c.fetchWaiterCount("c") == 2 })
    #expect(await eventually { await c.fetchWaiterCount("b") == 1 })
    let retryB = Task { await c.refresh(.retryNow(feedID: "b")) }
    #expect(await eventually { await c.fetchWaiterCount("b") == 2 })
    await r.release("c")
    #expect(await retryC.value.succeeded == ["c"])
    #expect(await eventually { await after.reports.count == 2 })
    pull.cancel()
    #expect(await pull.value.wasCancelled)
    await r.releaseAll()
    #expect(await retryB.value.succeeded == ["b"])
    #expect(await eventually { await after.reports.count >= 3 })
    for _ in 0..<50 { await Task.yield() }
    let reports = await after.reports
    #expect(reports.map(\.trigger) == [.retryNow(feedID: "c"), .launch, .retryNow(feedID: "b")]
      || reports.map(\.trigger) == [.launch, .retryNow(feedID: "c"), .retryNow(feedID: "b")])
    #expect(reports.filter { $0.trigger == .pullToRefresh }.isEmpty)
  }

  @Test func batchHandsItsReportToTheAfterRefreshStepOnce() async {
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(FakeFeedRefresher(failing: ["b"]), feeds: feeds("a", "b"), after: after)
    _ = await c.refresh(.pullToRefresh)
    let reports = await after.reports
    #expect(reports.count == 1)
    #expect(reports.first?.succeeded == ["a"])
    #expect(reports.first?.failed.keys.sorted() == ["b"])
  }

  @Test func overlappingTriggersSharingOneBatchRunTheStepOnce() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a"), after: after)
    let first = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    _ = await (first.value, second.value)
    #expect(await after.reports.count == 1)
  }

  @Test func retryNowAlsoRunsTheStep() async {
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(FakeFeedRefresher(), feeds: feeds("a", "b"), after: after)
    _ = await c.refresh(.retryNow(feedID: "b"))
    let reports = await after.reports
    #expect(reports.map(\.succeeded) == [["b"]])
    #expect(reports.first?.trigger == .retryNow(feedID: "b"))
  }

  @Test func stepGetsTheTriggerThatStartedTheBatch() async {
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(FakeFeedRefresher(), feeds: feeds("a"), after: after)
    _ = await c.refresh(.pullToRefresh)
    #expect(await after.reports.map(\.trigger) == [.pullToRefresh])
  }

  @Test func retryNowJoiningTheBatchFetchRunsTheStepOnce() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a"), after: after)
    let batch = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await r.waitingCount == 1 })
    let retry = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await c.fetchWaiterCount("a") == 2 })
    await r.releaseAll()
    let (_, retried) = await (batch.value, retry.value)
    #expect(retried.succeeded == ["a"])
    #expect(await c.finishedFetchCount == 1)
    #expect(await after.reports.map(\.trigger) == [.pullToRefresh])
  }

  /// A batch cancelled after a feed was written still runs the step, so written items reach
  /// retention, the badge and widgets.
  @Test func cancelledBatchAfterAPartialWriteStillRunsTheStep() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), after: after)
    let run = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await r.waitingCount == 2 })
    await r.releaseFirst()
    #expect(await eventually { await c.finishedFetchCount == 1 })
    run.cancel()
    #expect(await run.value.wasCancelled)
    #expect(await eventually { await after.reports.count == 1 })
    let report = await after.reports.first
    #expect(report?.succeeded.count == 1)
    #expect(report?.wasCancelled == true)
    #expect(report?.trigger == .backgroundTask)
  }

  /// Pins the guard: a cancelled batch that wrote nothing skips the step.
  @Test func cancelledBatchThatWroteNothingSkipsTheStep() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a"), after: after)
    let run = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await r.waitingCount == 1 })
    run.cancel()
    #expect(await run.value.wasCancelled)
    #expect(await eventually { await c.finishedFetchCount == 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.isEmpty)
  }

  @Test func cancelledRetryNowSkipsTheStep() async {
    let r = FakeFeedRefresher(gated: true)
    let after = RecordingAfterRefresh()
    let c = makeCoordinator(r, feeds: feeds("a"), after: after)
    let retry = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await r.waitingCount == 1 })
    retry.cancel()
    #expect(await retry.value.wasCancelled)
    #expect(await eventually { await c.finishedFetchCount == 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await after.reports.isEmpty)
  }

  /// Pins the `wasCancelled` half of the guard: an uncancelled batch that wrote nothing (every
  /// feed failed or was in backoff) still runs the step, e.g. to clear the badge and run retention.
  @Test func uncancelledBatchThatWroteNothingStillRunsTheStep() async {
    let store = FakeHealthStore()
    var health = FeedHealth()
    FeedHealthTracker().recordFailure(&health, .timeout, at: t0)
    store.setHealth(health, for: "c")  // just failed, so in backoff at t0
    let after = RecordingAfterRefresh()
    let c = RefreshCoordinator(
      feeds: { feeds("a", "b", "c") },
      refresher: FakeFeedRefresher(failing: ["a", "b"]),
      healthStore: store,
      classify: { _ in .timeout },
      now: { t0 },
      afterRefresh: after)
    _ = await c.refresh(.macTimer)
    let reports = await after.reports
    #expect(reports.count == 1)
    #expect(reports.first?.wasCancelled == false)
    #expect(reports.first?.succeeded.isEmpty == true)
    #expect(reports.first?.failed.keys.sorted() == ["a", "b"])
    #expect(reports.first?.skippedForBackoff == ["c"])
  }
}

/// Throws `CancellationError` for `cancelling` once `gate` opens, though nobody cancelled it
/// (models a refresher that gives up by itself); every other feed succeeds.
private struct SelfCancellingRefresher: FeedRefreshing {
  let cancelling: String
  let gate: Gate
  func refresh(_ feed: RefreshFeed) async throws {
    guard feed.id == cancelling else { return }
    await gate.wait()
    throw CancellationError()
  }
}

/// Names the task that calls the coordinator, so a test can tell callers apart.
private enum Caller {
  @TaskLocal static var name = ""
}

/// The coordinator's feed list. Records the `Caller` of each call; from call `holdingFromCall`
/// on, each call waits until `release()`.
private actor HeldFeedList {
  private let list: [RefreshFeed]
  private let holdingFromCall: Int
  private let gate = Gate()
  private(set) var callers: [String] = []
  init(_ list: [RefreshFeed], holdingFromCall: Int) {
    self.list = list
    self.holdingFromCall = holdingFromCall
  }
  func get() async -> [RefreshFeed] {
    callers.append(Caller.name)
    if callers.count >= holdingFromCall { await gate.wait() }
    return list
  }
  func release() async { await gate.open() }
}
