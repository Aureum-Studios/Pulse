import Foundation
import Testing
@testable import RefreshCoordinator

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// AUR-72: the iOS BGTask handler is registered once at launch, before the library store is
/// known to open, through `BackgroundRefreshForwarder`.
struct BackgroundRefreshForwarderTests {
  private func runner(_ r: FakeFeedRefresher, _ sched: FakeScheduler) -> BackgroundRefreshRunner {
    let coordinator = RefreshCoordinator(
      feeds: { [RefreshFeed(id: "a", url: URL(string: "https://a.x/f")!)] },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 })
    return BackgroundRefreshRunner(coordinator: coordinator, scheduler: sched, interval: { .hourly }, now: { t0 })
  }

  @Test func forwardsTheTaskToTheLoadedSessionsRunner() async {
    let r = FakeFeedRefresher()
    let sched = FakeScheduler()
    let forwarder = BackgroundRefreshForwarder()
    forwarder.attach(runner(r, sched))

    let task = FakeBackgroundTask()
    await forwarder.handle(task)

    #expect(await r.calls == ["a"])
    #expect(sched.requests.value == [t0 + 3600])
    #expect(task.completed.value == [true])
  }

  @Test func completesTheTaskWithFailureWhenNothingIsLoaded() async {
    let forwarder = BackgroundRefreshForwarder()

    let task = FakeBackgroundTask()
    await forwarder.handle(task)

    #expect(task.completed.value == [false])
  }

  /// Failed launch, then Try Again opens the store: later tasks reach the new session.
  @Test func forwardsOnceASessionIsAttachedAfterARetry() async {
    let forwarder = BackgroundRefreshForwarder()
    let beforeRetry = FakeBackgroundTask()
    await forwarder.handle(beforeRetry)

    let r = FakeFeedRefresher()
    forwarder.attach(runner(r, FakeScheduler()))
    let afterRetry = FakeBackgroundTask()
    await forwarder.handle(afterRetry)

    #expect(beforeRetry.completed.value == [false])
    #expect(afterRetry.completed.value == [true])
    #expect(await r.calls == ["a"])
  }
}
