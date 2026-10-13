import Foundation
import Testing
@testable import RefreshCoordinator

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

struct RefreshIntervalTests {
  @Test func intervalIsAnEarliestBeginRequestNotADeadline() {
    #expect(RefreshInterval.every30Minutes.earliestBeginDate(after: t0) == t0 + 1800)
    #expect(RefreshInterval.hourly.earliestBeginDate(after: t0) == t0 + 3600)
    #expect(RefreshInterval.manualOnly.earliestBeginDate(after: t0) == nil)
  }

  @Test func rawValuesAreStableForSettings() {
    #expect(RefreshInterval(rawValue: "hourly") == .hourly)
    #expect(RefreshInterval.allCases.count == 5)
  }
}

final class FakeBackgroundTask: BackgroundRefreshTask, @unchecked Sendable {
  let completed = LockedBox<[Bool]>([])
  let expiration = LockedBox<(@Sendable () -> Void)?>(nil)
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) { expiration.mutate { $0 = handler } }
  func setTaskCompleted(success: Bool) { completed.mutate { $0.append(success) } }
}

final class FakeScheduler: BackgroundRefreshScheduling, @unchecked Sendable {
  let requests = LockedBox<[Date]>([])
  let cancels = LockedBox<Int>(0)
  func submit(earliestBeginDate: Date) throws { requests.mutate { $0.append(earliestBeginDate) } }
  func cancelPending() { cancels.mutate { $0 += 1 } }
}

struct BackgroundRefreshRunnerTests {
  private func coordinator(_ r: FakeFeedRefresher, _ ids: [String] = ["a", "b"]) -> RefreshCoordinator {
    RefreshCoordinator(
      feeds: { ids.map { RefreshFeed(id: $0, url: URL(string: "https://\($0).x/f")!) } },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 })
  }

  @Test func reschedulesNextRequestThenRefreshesAndCompletes() async {
    let r = FakeFeedRefresher(failing: ["b"])
    let sched = FakeScheduler()
    let runner = BackgroundRefreshRunner(coordinator: coordinator(r), scheduler: sched, interval: { .hourly }, now: { t0 })
    let task = FakeBackgroundTask()
    await runner.handle(task)
    #expect(sched.requests.value == [t0 + 3600])
    #expect(Set(await r.calls) == ["a", "b"])
    // A failing feed is isolated: the OS task still reports success.
    #expect(task.completed.value == [true])
  }

  @Test func expirationCancelsTheBatchAndReportsFailureOnce() async {
    let r = FakeFeedRefresher(gated: true)
    let runner = BackgroundRefreshRunner(coordinator: coordinator(r, ["a", "b", "c", "d", "e"]), scheduler: FakeScheduler(), interval: { .hourly }, now: { t0 })
    let task = FakeBackgroundTask()
    let run = Task { await runner.handle(task) }
    #expect(await eventually { await r.waitingCount > 0 })
    task.expiration.value?()
    await r.releaseAll()
    await run.value
    #expect(task.completed.value == [false])
  }

  @Test func submitErrorsAreReportedNotSwallowed() async {
    struct Boom: Error {}
    final class Failing: BackgroundRefreshScheduling, @unchecked Sendable {
      func submit(earliestBeginDate: Date) throws { throw Boom() }
      func cancelPending() {}
    }
    let errors = LockedBox<[String]>([])
    let runner = BackgroundRefreshRunner(
      coordinator: coordinator(FakeFeedRefresher()), scheduler: Failing(), interval: { .hourly },
      now: { t0 }, onScheduleError: { e in errors.mutate { $0.append(String(describing: e)) } })
    let task = FakeBackgroundTask()
    await runner.handle(task)
    #expect(errors.value == ["Boom()"])
    #expect(task.completed.value == [true])  // the refresh still ran
  }

  @Test func manualOnlyCancelsPendingRequestsInsteadOfSubmitting() throws {
    let sched = FakeScheduler()
    let runner = BackgroundRefreshRunner(coordinator: coordinator(FakeFeedRefresher()), scheduler: sched, interval: { .manualOnly }, now: { t0 })
    try runner.scheduleNext()
    #expect(sched.requests.value.isEmpty)
    #expect(sched.cancels.value == 1)
  }
}

struct PeriodicRefreshLoopTests {
  @Test func firesMacTimerTriggerEachTickUntilCancelled() async {
    let r = FakeFeedRefresher()
    let c = RefreshCoordinator(
      feeds: { [RefreshFeed(id: "a", url: URL(string: "https://a.x/f")!)] },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 })
    let sleeps = LockedBox<[TimeInterval]>([])
    let loop = PeriodicRefreshLoop(coordinator: c, interval: { .every15Minutes }) { seconds in
      sleeps.mutate { $0.append(seconds) }
      if sleeps.value.count > 3 { throw CancellationError() }
      await Task.yield()
    }
    await loop.run()
    #expect(sleeps.value == [900, 900, 900, 900])
    #expect(await r.calls.count == 3)
  }

  @Test func manualOnlyDoesNotTick() async {
    let r = FakeFeedRefresher()
    let c = RefreshCoordinator(feeds: { [] }, refresher: r, healthStore: FakeHealthStore(), now: { t0 })
    let slept = LockedBox(0)
    await PeriodicRefreshLoop(coordinator: c, interval: { .manualOnly }) { _ in slept.mutate { $0 += 1 } }.run()
    #expect(slept.value == 0)
  }
}
