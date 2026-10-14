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
  _ refresher: FakeFeedRefresher, feeds list: [RefreshFeed], after: RecordingAfterRefresh
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { list },
    refresher: refresher,
    healthStore: FakeHealthStore(),
    classify: { _ in .timeout },
    now: { t0 },
    afterRefresh: after
  )
}

struct AfterRefreshTests {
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
