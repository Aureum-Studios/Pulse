import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func makeCoordinator(
  _ refresher: FakeFeedRefresher,
  feeds list: [RefreshFeed],
  store: FakeHealthStore = FakeHealthStore(),
  maxConcurrent: Int = 4,
  permits: any RefreshPermitting = UnlimitedRefreshPermits(),
  now: Date = t0
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { list },
    refresher: refresher,
    healthStore: store,
    configuration: .init(maxConcurrentFeeds: maxConcurrent),
    classify: { ($0 as? FakeError).map { _ in .timeout } ?? .other },
    permits: permits,
    now: { now }
  )
}

/// A store where `id` failed at t0, so it is in backoff until t0 + 15 min.
private func backedOffStore(_ id: String) -> FakeHealthStore {
  let store = FakeHealthStore()
  var h = FeedHealth()
  FeedHealthTracker().recordFailure(&h, .timeout, at: t0)
  store.setHealth(h, for: id)
  return store
}

struct RefreshCoordinatorTests {
  @Test func oneFailingFeedDoesNotAbortTheBatch() async {
    let r = FakeFeedRefresher(failing: ["b"])
    let store = FakeHealthStore()
    let c = makeCoordinator(r, feeds: feeds("a", "b", "c", "d"), store: store)
    let report = await c.refresh(.launch)
    #expect(Set(await r.calls) == ["a", "b", "c", "d"])
    #expect(report.succeeded == ["a", "c", "d"])
    #expect(report.failed.keys.sorted() == ["b"])
    #expect(report.failed["b"] == .timeout)
    #expect(store.health(for: "b").consecutiveFailures == 1)
    #expect(store.health(for: "a").lastSuccessAt == t0)
  }

  @Test func neverExceedsMaxConcurrentFeeds() async {
    let r = FakeFeedRefresher(gated: true)
    let c = makeCoordinator(r, feeds: feeds("a", "b", "c", "d", "e", "f", "g"), maxConcurrent: 3)
    let run = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await r.waitingCount == 3 })
    // Give the scheduler a chance to (incorrectly) start more.
    for _ in 0..<50 { await Task.yield() }
    #expect(await r.inFlight == 3)
    await r.releaseAll()
    let report = await run.value
    #expect(report.succeeded.count == 7)
    #expect(await r.maxInFlight == 3)
  }

  @Test func everyFeedRunsThroughTheInjectedPermit() async {
    let seen = LockedBox<[URL]>([])
    let r = FakeFeedRefresher()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), permits: RecordingPermits(seen: seen))
    _ = await c.refresh(.launch)
    #expect(Set(seen.value.map(\.host!)) == ["a.example", "b.example"])
  }

  @Test func automaticTriggersSkipFeedsInBackoffButRetryNowDoesNot() async {
    let store = backedOffStore("b")
    let r = FakeFeedRefresher()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), store: store)

    for trigger in [RefreshTrigger.launch, .backgroundTask, .macTimer] {
      let report = await c.refresh(trigger)
      #expect(report.skippedForBackoff == ["b"], "\(trigger)")
    }
    #expect(!(await r.calls).contains("b"))

    let retry = await c.refresh(.retryNow(feedID: "b"))
    #expect(retry.succeeded == ["b"])
    #expect(await r.calls.last == "b")
    #expect(store.health(for: "b").isHealthy)
  }

  // AUR-71: a pull is user-initiated, so like Retry Now it ignores backoff.
  @Test func pullToRefreshRefreshesFeedsInBackoff() async {
    let store = backedOffStore("b")
    let r = FakeFeedRefresher()
    let c = makeCoordinator(r, feeds: feeds("a", "b"), store: store)
    let report = await c.refresh(.pullToRefresh)
    #expect(report.skippedForBackoff.isEmpty)
    #expect(report.succeeded == ["a", "b"])
    #expect(Set(await r.calls) == ["a", "b"])
    #expect(store.health(for: "b").isHealthy)
  }

  // AUR-71: a pull that joins an automatic batch (which skipped "b") still refreshes "b".
  @Test func pullJoiningAnAutomaticBatchStillRefreshesFeedsInBackoff() async {
    let store = backedOffStore("b")
    let r = FakeFeedRefresher(gated: true)
    let c = makeCoordinator(r, feeds: feeds("a", "b"), store: store)
    let launch = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 1 })
    let pull = Task { await c.refresh(.pullToRefresh) }
    #expect(await eventually { await c.batchWaiterCount == 2 })
    await r.releaseAll()
    let (l, p) = await (launch.value, pull.value)
    #expect(l.skippedForBackoff == ["b"] && l.succeeded == ["a"])
    #expect(p.skippedForBackoff.isEmpty && p.succeeded == ["a", "b"])
    #expect(p.trigger == .pullToRefresh)
    #expect((await r.calls).sorted() == ["a", "b"])
    #expect(store.health(for: "b").isHealthy)
  }

  @Test func overlappingTriggersCoalesceIntoOneBatch() async {
    let r = FakeFeedRefresher(gated: true)
    let c = makeCoordinator(r, feeds: feeds("a", "b"))
    let first = Task { await c.refresh(.launch) }
    #expect(await eventually { await r.waitingCount == 2 })
    let second = Task { await c.refresh(.pullToRefresh) }
    for _ in 0..<20 { await Task.yield() }
    await r.releaseAll()
    let (r1, r2) = await (first.value, second.value)
    #expect(r1.succeeded == ["a", "b"] && r2.succeeded == ["a", "b"])
    #expect(r1.trigger == .launch && r2.trigger == .pullToRefresh)  // each caller's own trigger
    #expect(await r.calls.count == 2)
  }

  @Test func cancellationStopsUnstartedFeedsWithoutRecordingFailures() async {
    let r = FakeFeedRefresher(gated: true)
    let store = FakeHealthStore()
    let c = makeCoordinator(r, feeds: feeds("a", "b", "c"), store: store, maxConcurrent: 1)
    let run = Task { await c.refresh(.backgroundTask) }
    #expect(await eventually { await r.waitingCount == 1 })
    run.cancel()
    await r.releaseAll()
    let report = await run.value
    #expect(report.wasCancelled)
    // Cancellation reaches each feed asynchronously, so a feed whose slot was handed over at
    // that instant may still start (then sees cancellation). It must never count as a failure.
    // Child tasks race for the single slot, so which feed started first isn't fixed.
    let calls = await r.calls
    #expect(Set(calls).count == calls.count)  // nothing fetched twice
    #expect(report.succeeded.count < 3)
    #expect(report.failed.isEmpty)
    #expect(["a", "b", "c"].allSatisfy { store.health(for: $0).consecutiveFailures == 0 })
  }

  @Test func emptyLibraryIsANoOp() async {
    let r = FakeFeedRefresher()
    let report = await makeCoordinator(r, feeds: []).refresh(.launch)
    #expect(report.succeeded.isEmpty && report.failed.isEmpty && !report.wasCancelled)
  }
}

final class LockedBox<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var _value: T
  init(_ v: T) { _value = v }
  var value: T { lock.withLock { _value } }
  func mutate(_ f: (inout T) -> Void) { lock.withLock { f(&_value) } }
}

struct RecordingPermits: RefreshPermitting {
  let seen: LockedBox<[URL]>
  func withPermit<T: Sendable>(
    for url: URL, operation: @Sendable () async throws -> T
  ) async rethrows -> T {
    seen.mutate { $0.append(url) }
    return try await operation()
  }
}
