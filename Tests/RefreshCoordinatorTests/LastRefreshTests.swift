import FeedHealth
import Foundation
import Testing
@testable import RefreshCoordinator

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private final class Clock: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Date
  init(_ d: Date) { value = d }
  var now: Date { lock.withLock { value } }
  func set(_ d: Date) { lock.withLock { value = d } }
}

private func coordinator(
  _ r: FakeFeedRefresher, _ ids: [String], store: any LastRefreshStoring, clock: Clock,
  policy: LastRefreshPolicy = .default
) -> RefreshCoordinator {
  RefreshCoordinator(
    feeds: { ids.map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/feed")!) } },
    refresher: r, healthStore: FakeHealthStore(), now: { clock.now },
    afterRefresh: LastRefreshRecorder(store: store, policy: policy, now: { clock.now }))
}

/// Counts accepted writes; delegates the rule to the real in-memory store.
private final class SpyLastRefreshStore: LastRefreshStoring, @unchecked Sendable {
  private let inner = InMemoryLastRefreshStore()
  private let lock = NSLock()
  private var count = 0
  var writes: Int { lock.withLock { count } }
  var lastSuccessfulRefresh: Date? { inner.lastSuccessfulRefresh }
  func recordSuccess(at date: Date, now: Date) {
    let before = inner.lastSuccessfulRefresh
    inner.recordSuccess(at: date, now: now)
    if inner.lastSuccessfulRefresh != before { lock.withLock { count += 1 } }
  }
}

/// Every feed succeeds at once except `blocking`, which waits until its task is cancelled.
private actor SplitRefresher: FeedRefreshing {
  private let blocking: String
  private(set) var isBlocked = false
  init(blocking: String) { self.blocking = blocking }
  func refresh(_ feed: RefreshFeed) async throws {
    guard feed.id == blocking else { return }
    isBlocked = true
    while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
    throw CancellationError()
  }
}

struct LastRefreshRecorderTests {
  @Test func defaultPolicyIsAnySuccess() {
    #expect(LastRefreshPolicy.default == .anySuccess)
  }

  @Test func completedBatchWithASuccessRecordsOnce() async {
    let store = SpyLastRefreshStore()
    let c = coordinator(FakeFeedRefresher(failing: ["b"]), ["a", "b"], store: store, clock: Clock(t0))
    await c.refresh(.pullToRefresh)
    #expect(store.lastSuccessfulRefresh == t0)
    #expect(store.writes == 1)
  }

  @Test func allFailingBatchDoesNotRecord() async {
    let store = InMemoryLastRefreshStore()
    let c = coordinator(FakeFeedRefresher(failing: ["a"]), ["a"], store: store, clock: Clock(t0))
    await c.refresh(.backgroundTask)
    #expect(store.lastSuccessfulRefresh == nil)
  }

  @Test func retryNowOfOneFeedDoesNotMoveLastRefreshed() async {
    let store = InMemoryLastRefreshStore()
    let c = coordinator(FakeFeedRefresher(), ["a", "b"], store: store, clock: Clock(t0))
    await c.refresh(.retryNow(feedID: "a"))
    #expect(store.lastSuccessfulRefresh == nil)
  }

  /// Feed a succeeds, feed b is still fetching when the batch is cancelled: the batch has a
  /// success, so only the cancellation guards keep it from counting.
  @Test func cancelledBatchWithASuccessDoesNotRecord() async {
    let store = SpyLastRefreshStore()
    let r = SplitRefresher(blocking: "b")
    let c = RefreshCoordinator(
      feeds: { ["a", "b"].map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/feed")!) } },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 },
      afterRefresh: LastRefreshRecorder(store: store, now: { t0 }))
    let task = Task { await c.refresh(.backgroundTask) }
    while true {
      let done = await c.finishedFetchCount
      let blocked = await r.isBlocked
      if done >= 1 && blocked { break }
      await Task.yield()
    }
    task.cancel()
    #expect(await task.value.wasCancelled)
    // b's cancelled fetch finishes, then the batch would run its completion step.
    while await c.finishedFetchCount < 2 { await Task.yield() }
    for _ in 0..<200 { await Task.yield() }
    #expect(store.lastSuccessfulRefresh == nil)
    #expect(store.writes == 0)
  }

  @Test func batchReplacesAStoredTimeAheadOfTheClock() async {
    let store = SpyLastRefreshStore()
    let ahead = t0.addingTimeInterval(86_400)
    store.recordSuccess(at: ahead, now: ahead)
    let c = coordinator(FakeFeedRefresher(), ["a"], store: store, clock: Clock(t0))
    await c.refresh(.pullToRefresh)
    #expect(store.lastSuccessfulRefresh == t0)
  }

  @Test(arguments: [
    (Set(["a"]), [String: FeedFailureClass](), LastRefreshPolicy.anySuccess, true),
    (Set(["a"]), ["b": FeedFailureClass.timeout], .anySuccess, true),
    (Set(["a"]), ["b": FeedFailureClass.timeout], .allSucceeded, false),
    (Set(["a"]), [:], .allSucceeded, true),
    (Set<String>(), [:], .anySuccess, false),
    (Set<String>(), [:], .allSucceeded, false),
  ])
  func policy(succeeded: Set<String>, failed: [String: FeedFailureClass], policy: LastRefreshPolicy, counts: Bool) {
    var report = RefreshReport(trigger: .launch)
    report.succeeded = succeeded
    report.failed = failed
    #expect(policy.counts(report) == counts)
  }
}

/// `UserDefaults` whose values live in this object, not in cfprefsd. A real suite's value lives
/// in cfprefsd, a daemon shared by every process: when it restarts (or runs out of file
/// descriptors, which leaked suites caused), an unflushed value is dropped between two writes
/// and the older write wins (AUR-83). The rule tests need only the store's read-compare-write;
/// `userDefaultsStorePersistsAcrossInstances` keeps a real suite.
private final class InProcessDefaults: UserDefaults, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Any] = [:]
  init() { super.init(suiteName: nil)! }
  override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
  override func set(_ value: Any?, forKey key: String) { lock.withLock { values[key] = value } }
}

/// Both stores share the rules, so every rule runs against both.
private func stores() -> [any LastRefreshStoring] {
  [InMemoryLastRefreshStore(), UserDefaultsLastRefreshStore(defaults: InProcessDefaults())]
}

struct LastRefreshStoreTests {
  @Test func outOfOrderOlderWriteIsIgnored() {
    for store in stores() {
      store.recordSuccess(at: t0, now: t0)
      store.recordSuccess(at: t0.addingTimeInterval(-60), now: t0)
      #expect(store.lastSuccessfulRefresh == t0, "\(type(of: store))")
    }
  }

  @Test func newerWriteReplaces() {
    for store in stores() {
      store.recordSuccess(at: t0, now: t0)
      store.recordSuccess(at: t0.addingTimeInterval(60), now: t0.addingTimeInterval(60))
      #expect(store.lastSuccessfulRefresh == t0.addingTimeInterval(60), "\(type(of: store))")
    }
  }

  /// A success recorded while the clock ran ahead must not pin the value forever.
  @Test func storedValueAheadOfTheClockIsReplaced() {
    for store in stores() {
      let ahead = t0.addingTimeInterval(86_400)
      store.recordSuccess(at: ahead, now: ahead)
      store.recordSuccess(at: t0, now: t0)
      #expect(store.lastSuccessfulRefresh == t0, "\(type(of: store))")
    }
  }

  @Test func userDefaultsStorePersistsAcrossInstances() {
    let suite = "pulse.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    UserDefaultsLastRefreshStore(defaults: defaults).recordSuccess(at: t0, now: t0)
    #expect(UserDefaultsLastRefreshStore(defaults: defaults).lastSuccessfulRefresh == t0)
  }
}

private actor ReportSpy: RefreshCompletionHandling {
  private(set) var reports: [RefreshReport] = []
  func refreshDidFinish(_ report: RefreshReport) async { reports.append(report) }
}

/// `RefreshCompletionSequence` runs every handler, in order, with the same report.
struct RefreshCompletionSequenceTests {
  @Test func runsEveryHandlerInOrderWithTheSameReport() async {
    let log = OrderLog()
    let sequence = RefreshCompletionSequence([Tagged("step", log), Tagged("recorder", log)])
    var report = RefreshReport(trigger: .pullToRefresh)
    report.succeeded = ["a"]
    await sequence.refreshDidFinish(report)
    #expect(await log.entries == ["step:pullToRefresh", "recorder:pullToRefresh"])
  }

  @Test func coordinatorWithStepAndRecorderRunsBoth() async {
    let spy = ReportSpy()
    let store = InMemoryLastRefreshStore()
    let c = RefreshCoordinator(
      feeds: { [RefreshFeed(id: "a", url: URL(string: "https://a.example/feed")!)] },
      refresher: FakeFeedRefresher(), healthStore: FakeHealthStore(), now: { t0 },
      afterRefresh: RefreshCompletionSequence([spy, LastRefreshRecorder(store: store, now: { t0 })]))
    await c.refresh(.launch)
    #expect(await spy.reports.count == 1)
    #expect(store.lastSuccessfulRefresh == t0)
  }

  /// AUR-38's step still runs for a cancelled batch with a success; the recorder must not record.
  @Test func cancelledBatchWithASuccessRunsTheStepButNotTheRecorder() async {
    let spy = ReportSpy()
    let store = SpyLastRefreshStore()
    let r = SplitRefresher(blocking: "b")
    let c = RefreshCoordinator(
      feeds: { ["a", "b"].map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/feed")!) } },
      refresher: r, healthStore: FakeHealthStore(), now: { t0 },
      afterRefresh: RefreshCompletionSequence([spy, LastRefreshRecorder(store: store, now: { t0 })]))
    let task = Task { await c.refresh(.backgroundTask) }
    while true {
      let done = await c.finishedFetchCount
      let blocked = await r.isBlocked
      if done >= 1 && blocked { break }
      await Task.yield()
    }
    task.cancel()
    _ = await task.value
    while await spy.reports.isEmpty { await Task.yield() }
    #expect(await spy.reports.first?.wasCancelled == true)
    #expect(store.writes == 0)
  }
}

private actor OrderLog {
  private(set) var entries: [String] = []
  func add(_ s: String) { entries.append(s) }
}

private struct Tagged: RefreshCompletionHandling {
  let tag: String
  let log: OrderLog
  init(_ tag: String, _ log: OrderLog) { self.tag = tag; self.log = log }
  func refreshDidFinish(_ report: RefreshReport) async { await log.add("\(tag):\(report.trigger)") }
}
