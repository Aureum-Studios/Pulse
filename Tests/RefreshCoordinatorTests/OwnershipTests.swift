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
    #expect(await eventually { await c.batchWaiterCount == 2 })  // the pull has joined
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
    // Retry a joined the batch's fetch of a; c's fetch is queued for a slot (batch + retry).
    #expect(await eventually { await c.fetchWaiterCount("a") == 2 })
    #expect(await eventually { await c.fetchWaiterCount("c") == 2 })
    // c's fetch queues for a slot from its own task, unordered with the joins above (AUR-86): wait for it.
    #expect(await eventually { await c.slotWaiterCount == 1 })
    #expect(await r.inFlight == 2)
    await r.releaseAll()
    let (ra, rc, all) = await (retryA.value, retryC.value, batch.value)
    #expect(await r.maxInFlight == 2)
    #expect(await r.calls.sorted() == ["a", "b", "c"])  // no duplicate fetch of a or c
    #expect(ra.succeeded == ["a"] && ra.trigger == .retryNow(feedID: "a"))
    #expect(rc.succeeded == ["c"])
    #expect(all.succeeded == ["a", "b", "c"])
  }

  /// M2: overlapping batch triggers share one batch (one due-feed selection), not just fetches.
  @Test func overlappingBatchTriggersShareOneBatch() async {
    let r = FakeFeedRefresher(gated: true)
    let listings = LockedBox(0)
    let c = RefreshCoordinator(
      feeds: {
        listings.mutate { $0 += 1 }
        return [RefreshFeed(id: "a", url: URL(string: "https://a.example/f")!)]
      },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 })
    let first = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let second = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    _ = await (first.value, second.value)
    #expect(listings.value == 1)
  }

  /// M6: once every waiter has left, the batch is cancelled; a later trigger must start a
  /// fresh batch, never join the cancelled one (which would hand it a cancelled report).
  @Test func triggerAfterTheOnlyWaiterCancelledStartsAFreshBatch() async {
    let r = FakeFeedRefresher()
    let listing = Gate()  // the library read ignores cancellation, so the batch keeps draining
    let c = RefreshCoordinator(
      feeds: {
        await listing.wait()
        return [RefreshFeed(id: "a", url: URL(string: "https://a.example/f")!)]
      },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 })
    let background = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await listing.waiting == 1 })
    background.cancel()
    #expect(await background.value.wasCancelled)
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await listing.waiting == 2 })  // a fresh batch is listing feeds
    await listing.open()
    let report = await pull.value
    #expect(!report.wasCancelled && report.succeeded == ["a"])
  }

  /// R2: a cancelled fetch that is slow to stop must not evict its replacement when it
  /// finally finishes, or a third request starts a concurrent duplicate fetch.
  @Test func lateFinishOfACancelledFetchDoesNotEvictItsReplacement() async {
    let r = FakeFeedRefresher(gated: true, ignoresCancellation: true)
    let c = coordinator(r, ["a"])
    let first = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await r.waitingCount == 1 })
    first.cancel()
    #expect(await first.value.wasCancelled)  // returns at once; its fetch is still running
    let second = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await r.waitingCount == 2 })
    await r.releaseFirst()  // the cancelled fetch finally finishes
    #expect(await eventually { await c.finishedFetchCount == 1 })
    let third = Task { await c.refresh(.retryNow(feedID: "a")) }
    #expect(await eventually { await c.fetchWaiterCount("a") == 2 })  // joined the second
    await r.releaseAll()
    let (r2, r3) = await (second.value, third.value)
    #expect(await r.calls == ["a", "a"])
    #expect(r2.succeeded == ["a"] && r3.succeeded == ["a"])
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
