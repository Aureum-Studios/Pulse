import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

// AUR-46: thin behavior tests across the RefreshCoordinator + FeedHealth seam. Each test drives
// the coordinator through public triggers with the real `FeedHealthTracker`, a fake refresher
// and a controllable clock, and checks only what a user could observe: which feeds were fetched,
// the report, the post-refresh hand-off and the feed's health / banner.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
/// Small numbers so the cap is reached in a few failures: 60 s, 120 s, 240 s, then 300 s.
private let policy = FeedHealthPolicy(
  backoff: FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: 300)!,
  bannerThreshold: 3
)!

private struct Rig {
  let refresher: FakeFeedRefresher
  let store = FakeHealthStore()
  let clock = LockedBox(t0)
  let after = RecordingAfterRefresh()
  let tracker = FeedHealthTracker(policy: policy)
  let coordinator: RefreshCoordinator

  init(
    _ ids: [String], failing: Set<String> = [], gated: Bool = false, maxConcurrent: Int = 6,
    seed: (FakeHealthStore, FeedHealthTracker) -> Void = { _, _ in }
  ) {
    refresher = FakeFeedRefresher(failing: failing, gated: gated)
    seed(store, tracker)
    let list = ids.map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/feed")!) }
    let clock = self.clock
    coordinator = RefreshCoordinator(
      feeds: { list },
      refresher: refresher,
      healthStore: store,
      tracker: tracker,
      configuration: .init(maxConcurrentFeeds: maxConcurrent),
      classify: { ($0 as? FakeError).map { _ in .httpStatus(503) } ?? .other },
      now: { clock.value },
      afterRefresh: after)
  }

  var now: Date { clock.value }
  func health(_ id: String) -> FeedHealth { store.health(for: id) }
  func banner(_ id: String) -> FeedHealthBanner? { tracker.banner(for: health(id)) }
  func advance(to date: Date) { clock.mutate { $0 = date } }

  /// Moves the clock to when `id` is next due (if it is in backoff), then refreshes with `trigger`.
  /// At that moment every trigger fetches the feed, so the result doesn't depend on whether the
  /// trigger honours backoff.
  @discardableResult
  func refreshWhenDue(_ id: String, _ trigger: RefreshTrigger = .backgroundTask) async -> RefreshReport {
    if let next = health(id).nextAttemptAt { advance(to: next) }
    return await coordinator.refresh(trigger)
  }

  func calls(to id: String) async -> Int { await refresher.calls.filter { $0 == id }.count }
}

struct RefreshTriggerSeamTests {
  // AC: launch / pull / background triggers run a refresh, and results reach the post-refresh
  // step (store maintenance, badge, widget snapshot).
  @Test(arguments: [RefreshTrigger.launch, .pullToRefresh, .backgroundTask])
  func triggerRefreshesEveryFeedAndHandsResultsOn(_ trigger: RefreshTrigger) async {
    let rig = Rig(["a", "b"])
    let report = await rig.coordinator.refresh(trigger)
    #expect(Set(await rig.refresher.calls) == ["a", "b"])
    #expect(report.trigger == trigger)
    #expect(report.succeeded == ["a", "b"])
    #expect(rig.health("a").lastSuccessAt == t0 && rig.health("b").lastSuccessAt == t0)
    let handedOn = await rig.after.reports
    #expect(handedOn.map(\.succeeded) == [["a", "b"]])
    #expect(handedOn.map(\.trigger) == [trigger])
  }

  @Test func backgroundTaskHandlerRunsARefreshThatReachesThePostRefreshStep() async {
    let rig = Rig(["a", "b"])
    let runner = BackgroundRefreshRunner(
      coordinator: rig.coordinator, scheduler: FakeScheduler(), interval: { .hourly }, now: { t0 })
    let task = FakeBackgroundTask()
    await runner.handle(task)
    #expect(Set(await rig.refresher.calls) == ["a", "b"])
    #expect(await rig.after.reports.map(\.trigger) == [.backgroundTask])
    #expect(task.completed.value == [true])
  }

  // AC: failure isolation. A feed that keeps failing never stops other feeds being fetched or
  // marks them unhealthy, and they keep being refreshed while it waits out its backoff.
  @Test func aFeedThatKeepsFailingDoesNotAffectTheOthers() async {
    let rig = Rig(["a", "b", "c"], failing: ["b"])
    for _ in 0..<4 {
      let report = await rig.refreshWhenDue("b")
      #expect(report.succeeded == ["a", "c"])
      #expect(report.failed == ["b": .httpStatus(503)])
    }
    #expect(await rig.calls(to: "a") == 4)
    #expect(await rig.calls(to: "c") == 4)
    #expect(rig.health("a").isHealthy && rig.health("c").isHealthy)
    #expect(rig.banner("a") == nil && rig.banner("c") == nil)
    #expect(rig.health("b").consecutiveFailures == 4)
    // Healthy feeds are refreshed while the failing one waits out its backoff.
    rig.advance(to: rig.now + 1)
    let report = await rig.coordinator.refresh(.backgroundTask)
    #expect(report.succeeded == ["a", "c"])
    #expect(report.skippedForBackoff == ["b"])
    // Every batch still reached the post-refresh step with the successful feeds.
    #expect(await rig.after.reports.allSatisfy { $0.succeeded == ["a", "c"] })
    #expect(await rig.after.reports.count == 5)
  }

  // AC: failure isolation, deterministically: a feed that fails while the others are still being
  // fetched doesn't cancel or fail them.
  @Test func aFeedFailingMidBatchDoesNotCancelTheFeedsStillFetching() async {
    let rig = Rig(["a", "b", "c"], failing: ["b"], gated: true)
    let batch = Task { await rig.coordinator.refresh(.launch) }
    #expect(await eventually { await rig.refresher.waitingCount == 3 })
    await rig.refresher.release("b")
    #expect(await eventually { rig.health("b").consecutiveFailures == 1 })
    for _ in 0..<50 { await Task.yield() }  // room for a fail-fast batch to (wrongly) cancel a / c
    await rig.refresher.releaseAll()
    let report = await batch.value
    #expect(report.succeeded == ["a", "c"] && report.failed == ["b": .httpStatus(503)])
    #expect(!report.wasCancelled)
    #expect(rig.health("a").isHealthy && rig.health("c").isHealthy)
  }

  // AC: concurrency is bounded. Retry Now shares the same bound as a running batch.
  @Test func retryNowWaitsForASlotWhileABatchHoldsThemAll() async {
    let rig = Rig(["a", "b", "c"], gated: true, maxConcurrent: 2) { store, tracker in
      var h = FeedHealth()
      tracker.recordFailure(&h, .timeout, at: t0)  // "c" is in backoff, so the batch skips it
      store.setHealth(h, for: "c")
    }
    let batch = Task { await rig.coordinator.refresh(.launch) }
    #expect(await eventually { await rig.refresher.waitingCount == 2 })
    let retry = Task { await rig.coordinator.refresh(.retryNow(feedID: "c")) }
    #expect(await eventually { await rig.coordinator.slotWaiterCount == 1 })
    for _ in 0..<50 { await Task.yield() }
    #expect(await rig.refresher.inFlight == 2)
    #expect(await !rig.refresher.calls.contains("c"))
    await rig.refresher.releaseAll()
    let (b, r) = await (batch.value, retry.value)
    #expect(b.succeeded == ["a", "b"] && b.skippedForBackoff == ["c"])
    #expect(r.succeeded == ["c"])
    #expect(await rig.refresher.maxInFlight == 2)
  }
}

struct FeedHealthEscalationSeamTests {
  // AC: repeated refresh failures escalate to the banner at the threshold, not before.
  @Test func repeatedFailuresEscalateToTheBanner() async throws {
    let rig = Rig(["a", "b"], failing: ["b"])
    await rig.refreshWhenDue("b", .launch)
    await rig.refreshWhenDue("b", .pullToRefresh)
    #expect(rig.banner("b") == nil)
    await rig.refreshWhenDue("b", .backgroundTask)
    let banner = try #require(rig.banner("b"))
    #expect(banner.consecutiveFailures == 3)
    #expect(banner.lastErrorClass == .httpStatus(503))
    #expect(banner.nextAttemptAt == rig.health("b").nextAttemptAt)
    #expect(banner.actions == [.retryNow, .openSite, .editURL, .unsubscribe])
    #expect(rig.banner("a") == nil)
  }

  // AC: backoff lengthens with each failure and stops growing at the cap; automatic triggers
  // don't fetch the feed before its next attempt.
  @Test func backoffLengthensThenCaps() async {
    let rig = Rig(["b"], failing: ["b"])
    var delays: [TimeInterval] = []
    for _ in 0..<6 {
      await rig.refreshWhenDue("b")
      let next = rig.health("b").nextAttemptAt!
      delays.append(next.timeIntervalSince(rig.now))
      // Just before it is due, every automatic trigger leaves it alone.
      let fetched = await rig.calls(to: "b")
      rig.advance(to: next - 1)
      for trigger in [RefreshTrigger.launch, .backgroundTask, .macTimer] {
        #expect(await rig.coordinator.refresh(trigger).skippedForBackoff == ["b"])
      }
      #expect(await rig.calls(to: "b") == fetched)
    }
    #expect(delays == [60, 120, 240, 300, 300, 300])
  }

  // AC: a success resets the streak and the backoff; the next failure starts from the base delay.
  @Test func successResetsBackoffAndClearsTheBanner() async {
    let rig = Rig(["b"], failing: ["b"])
    for _ in 0..<5 { await rig.refreshWhenDue("b") }
    #expect(rig.banner("b") != nil)
    await rig.refresher.setFailing([])
    let recovered = await rig.refreshWhenDue("b")
    #expect(recovered.succeeded == ["b"])
    #expect(rig.health("b").isHealthy)
    #expect(rig.health("b").nextAttemptAt == nil)
    #expect(rig.banner("b") == nil)
    // No longer in backoff: refreshed again straight away.
    #expect(await rig.coordinator.refresh(.backgroundTask).succeeded == ["b"])
    await rig.refresher.setFailing(["b"])
    await rig.coordinator.refresh(.backgroundTask)
    #expect(rig.health("b").consecutiveFailures == 1)
    #expect(rig.health("b").nextAttemptAt == rig.now + 60)
    #expect(rig.banner("b") == nil)
  }

  @Test func retryNowSuccessAlsoResetsBackoff() async {
    let rig = Rig(["b"], failing: ["b"])
    for _ in 0..<4 { await rig.refreshWhenDue("b") }
    await rig.refresher.setFailing([])
    // Still inside the capped backoff window; Retry Now ignores it and the success resets it.
    #expect(await rig.coordinator.refresh(.retryNow(feedID: "b")).succeeded == ["b"])
    #expect(rig.health("b").isHealthy && rig.banner("b") == nil)
    #expect(await rig.coordinator.refresh(.launch).succeeded == ["b"])
  }

  // AC: no auto-unsubscribe. However long a feed fails, it stays subscribed and keeps being
  // retried at the capped interval; Unsubscribe is only ever a banner action for the user.
  @Test func aFeedThatNeverRecoversIsRetriedForeverAndNeverDropped() async {
    let rig = Rig(["a", "b"], failing: ["b"])
    for _ in 0..<50 {
      let report = await rig.refreshWhenDue("b")
      #expect(report.failed.keys.sorted() == ["b"])
    }
    #expect(await rig.calls(to: "b") == 50)
    #expect(rig.health("b").consecutiveFailures == 50)
    #expect(rig.health("b").nextAttemptAt == rig.now + 300)
    #expect(rig.banner("b")?.actions.contains(.unsubscribe) == true)
    // Still the coordinator's to refresh: it is fetched again once due.
    await rig.refreshWhenDue("b")
    #expect(await rig.calls(to: "b") == 51)
  }
}
