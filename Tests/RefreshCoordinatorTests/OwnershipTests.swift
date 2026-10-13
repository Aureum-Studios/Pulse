import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func coordinator(
  _ r: FakeFeedRefresher, _ ids: [String], maxConcurrent: Int = 4
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { ids.map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/f")!) } },
    refresher: r, healthStore: FakeHealthStore(),
    configuration: .init(maxConcurrentFeeds: maxConcurrent), now: { t0 })
}

/// Review P2/P3/P4 + M9: cancellation ownership of a shared batch, Retry Now bound, loop cancel.
struct OwnershipTests {
  @Test func pullJoiningABackgroundBatchSurvivesTheBackgroundExpiry() async {
    let r = FakeFeedRefresher(gated: true)
    let c = coordinator(r, ["a", "b"])
    let background = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await r.waitingCount == 2 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    for _ in 0..<50 { await Task.yield() }
    background.cancel()  // BG task expired
    let bg = await background.value
    await r.releaseAll()
    let report = await pull.value
    #expect(bg.wasCancelled)
    #expect(report.trigger == .pullToRefresh)
    #expect(!report.wasCancelled)
    #expect(report.succeeded == ["a", "b"])
    #expect(await r.calls.count == 2)
  }

  @Test func backgroundTaskJoiningALaunchBatchCompletesFalsePromptlyOnExpiry() async {
    let r = FakeFeedRefresher(gated: true)
    let c = coordinator(r, ["a", "b"])
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 2 })
    let task = FakeBackgroundTask()
    let runner = BackgroundRefreshRunner(
      coordinator: c, scheduler: FakeScheduler(), interval: { .hourly }, now: { t0 })
    let handling = Task { await runner.handle(task) }
    #expect(await eventually { task.expiration.value != nil })
    task.expiration.value?()
    // Completed while feeds are still blocked, exactly once, and as a failure.
    #expect(await eventually { task.completed.value == [false] })
    #expect(await r.waitingCount == 2)
    await r.releaseAll()
    await handling.value
    #expect(task.completed.value == [false])
    let launched = await launch.value
    #expect(launched.succeeded == ["a", "b"] && !launched.wasCancelled)
  }

  @Test func retryNowRespectsTheBoundAndJoinsAnInFlightFetch() async {
    let r = FakeFeedRefresher(gated: true)
    let c = coordinator(r, ["a", "b", "c"], maxConcurrent: 2)
    let batch = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await r.waitingCount == 2 })
    let retryA = Task { await c.refresh(.retryNow(feedID: "a")) }
    let retryC = Task { await c.refresh(.retryNow(feedID: "c")) }
    for _ in 0..<100 { await Task.yield() }
    #expect(await r.inFlight == 2)
    await r.releaseAll()
    let (ra, rc, all) = await (retryA.value, retryC.value, batch.value)
    #expect(await r.maxInFlight == 2)
    #expect(await r.calls.sorted() == ["a", "b", "c"])  // no duplicate fetch of a or c
    #expect(ra.succeeded == ["a"] && ra.trigger == .retryNow(feedID: "a"))
    #expect(rc.succeeded == ["c"])
    #expect(all.succeeded == ["a", "b", "c"])
  }

  @Test func loopStopsWhenCancelledEvenIfSleepReturnsNormally() async {
    let r = FakeFeedRefresher()
    let c = coordinator(r, ["a"])
    let loop = PeriodicRefreshLoop(coordinator: c, interval: { .every15Minutes }) { _ in
      withUnsafeCurrentTask { $0?.cancel() }  // cancelled mid-sleep, sleep doesn't throw
    }
    await Task { await loop.run() }.value
    #expect(await r.calls.isEmpty)
  }
}
