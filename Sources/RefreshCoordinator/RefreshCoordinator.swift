import FeedHealth
import Foundation

/// Per-host (or any) admission control around one fetch. FeedFetching's
/// `PerHostConcurrencyLimiter` already has exactly this method, so it conforms with an empty
/// extension (see `FeedRefreshPipeline`).
public protocol RefreshPermitting: Sendable {
  func withPermit<T: Sendable>(
    for url: URL, operation: @Sendable () async throws -> T
  ) async rethrows -> T
}

/// No per-host limit; only the coordinator's global bound applies.
public struct UnlimitedRefreshPermits: RefreshPermitting {
  public init() {}
  public func withPermit<T: Sendable>(
    for url: URL, operation: @Sendable () async throws -> T
  ) async rethrows -> T {
    try await operation()
  }
}

/// Runs refresh batches for every trigger with bounded concurrency and per-feed failure
/// isolation (stories 92–95, 98–99).
///
/// - Every fetch (batch or Retry Now) takes one of `maxConcurrentFeeds` slots, then runs inside
///   the injected per-host `permits`.
/// - A feed is never fetched twice at once: a second request for an in-flight feed joins it.
/// - A feed that throws is recorded in FeedHealth and the batch continues.
/// - Overlapping batch triggers share one batch. The batch (and each feed fetch) is cancelled
///   only when every caller waiting on it is cancelled; a cancelled caller returns at once with
///   `wasCancelled` and its own trigger. Feeds cut off by cancellation aren't counted as failures.
public actor RefreshCoordinator {
  public struct Configuration: Sendable, Equatable {
    public var maxConcurrentFeeds: Int
    public init(maxConcurrentFeeds: Int = 6) {
      self.maxConcurrentFeeds = max(1, maxConcurrentFeeds)
    }
  }

  enum FeedOutcome: Sendable, Equatable {
    case success, failure(FeedFailureClass), cancelled
  }

  private let feeds: @Sendable () async -> [RefreshFeed]
  private let refresher: any FeedRefreshing
  private let healthStore: any RefreshHealthStoring
  private let tracker: FeedHealthTracker
  private let classify: @Sendable (any Error) -> FeedFailureClass
  private let permits: any RefreshPermitting
  private let now: @Sendable () -> Date
  private let afterRefresh: (any RefreshCompletionHandling)?
  private let slots: FetchSlots
  private var batch: SharedWork<RefreshReport>?
  private var fetches: [String: SharedWork<FeedOutcome>] = [:]

  // Test introspection (internal; used by @testable tests to sync without sleeps).
  var finishedFetchCount = 0
  var batchWaiterCount: Int { batch.map { $0.isFinished ? 0 : $0.waiterCount } ?? 0 }
  func fetchWaiterCount(_ id: String) -> Int { fetches[id]?.waiterCount ?? 0 }
  var slotWaiterCount: Int { slots.waitingCount }

  public init(
    feeds: @escaping @Sendable () async -> [RefreshFeed],
    refresher: any FeedRefreshing,
    healthStore: any RefreshHealthStoring,
    tracker: FeedHealthTracker = FeedHealthTracker(),
    configuration: Configuration = Configuration(),
    classify: @escaping @Sendable (any Error) -> FeedFailureClass = { _ in .other },
    permits: any RefreshPermitting = UnlimitedRefreshPermits(),
    now: @escaping @Sendable () -> Date = { Date() },
    afterRefresh: (any RefreshCompletionHandling)? = nil
  ) {
    self.feeds = feeds
    self.refresher = refresher
    self.healthStore = healthStore
    self.tracker = tracker
    self.classify = classify
    self.permits = permits
    self.now = now
    self.afterRefresh = afterRefresh
    self.slots = FetchSlots(configuration.maxConcurrentFeeds)
  }

  /// Refreshes due feeds for `trigger`. Never throws; inspect the report for per-feed results.
  /// The report always carries the caller's own `trigger`.
  @discardableResult
  public func refresh(_ trigger: RefreshTrigger) async -> RefreshReport {
    if case .retryNow(let id) = trigger {
      return await retry(id)
    }
    // Pick and join with no suspension in between (R1): joining is atomic on this actor.
    let (shared, ticket, _) = joinOrStart(&batch) { [self] _ in await self.runBatch(trigger) }
    guard var report = await shared.value(ticket) else {
      var cancelled = RefreshReport(trigger: trigger)
      cancelled.wasCancelled = true
      return cancelled
    }
    report.trigger = trigger
    // A pull that joined an automatic batch still owes the feeds that batch skipped (AUR-71).
    if trigger.isUserInitiated, !report.skippedForBackoff.isEmpty {
      await refreshSkipped(&report)
    }
    return report
  }

  /// Fetches, like Retry Now, the feeds a joined automatic batch skipped for backoff. As with
  /// Retry Now, the post-refresh step runs only if this call started a fetch itself.
  private func refreshSkipped(_ report: inout RefreshReport) async {
    let ids = report.skippedForBackoff
    report.skippedForBackoff = []
    var extra = RefreshReport(trigger: report.trigger)
    var startedAny = false
    let skipped = await feeds().filter { ids.contains($0.id) }
    await withTaskGroup(of: (String, FeedOutcome, Bool).self) { group in
      for feed in skipped {
        group.addTask { [self] in
          let (outcome, started) = await self.fetchOnce(feed)
          return (feed.id, outcome, started)
        }
      }
      for await (id, outcome, started) in group {
        extra.record(id, outcome)
        report.record(id, outcome)
        startedAny = startedAny || started
      }
    }
    if startedAny { await finish(extra) }
  }

  private func retry(_ id: String) async -> RefreshReport {
    var report = RefreshReport(trigger: .retryNow(feedID: id))
    guard let feed = await feeds().first(where: { $0.id == id }) else { return report }
    // User-initiated: FeedHealth decides that backoff doesn't apply.
    guard tracker.isDue(healthStore.health(for: id), at: now(), userInitiated: true) else {
      report.skippedForBackoff = [id]
      return report
    }
    let (outcome, started) = await fetchOnce(feed)
    report.record(id, outcome)
    // A Retry Now that joined another fetch (e.g. the batch's) leaves the step to its owner.
    if started { await finish(report) }
    return report
  }

  /// `trigger` is the one that started the batch; joiners re-stamp their own copy in `refresh`.
  private func runBatch(_ trigger: RefreshTrigger) async -> RefreshReport {
    var report = RefreshReport(trigger: trigger)
    let at = now()
    let userInitiated = trigger.isUserInitiated  // a pull ignores backoff (AUR-71)
    var due: [RefreshFeed] = []
    for feed in await feeds() {
      if tracker.isDue(healthStore.health(for: feed.id), at: at, userInitiated: userInitiated) {
        due.append(feed)
      } else {
        report.skippedForBackoff.insert(feed.id)
      }
    }
    await withTaskGroup(of: (String, FeedOutcome).self) { group in
      for feed in due {
        group.addTask { [self] in (feed.id, await self.fetchOnce(feed).outcome) }
      }
      for await (id, outcome) in group {
        report.record(id, outcome)
      }
    }
    await finish(report)
    return report
  }

  /// Post-refresh step (AUR-38). A cancelled refresh still runs it once at least one feed was
  /// written, so written items reach retention, the badge and widgets; one that wrote nothing skips.
  private func finish(_ report: RefreshReport) async {
    guard let afterRefresh, !(report.wasCancelled && report.succeeded.isEmpty) else { return }
    await afterRefresh.refreshDidFinish(report)
  }

  /// Joins the in-flight fetch of `feed` or starts one. Health is recorded once per fetch.
  /// `started` is false when this call joined a fetch someone else started.
  private func fetchOnce(_ feed: RefreshFeed) async -> (outcome: FeedOutcome, started: Bool) {
    let (shared, ticket, started) = joinOrStart(&fetches[feed.id]) { [self] identity in
      let outcome = await self.performFetch(feed)
      await self.finishFetch(feed.id, outcome, identity)
      return outcome
    }
    return (await shared.value(ticket) ?? .cancelled, started)
  }

  /// Joins `slot`'s work if it's still joinable, else starts new work there and joins that.
  /// Synchronous, so nothing can cancel the work between choosing it and registering.
  private func joinOrStart<V: Sendable>(
    _ slot: inout SharedWork<V>?,
    _ operation: @escaping @Sendable (SharedWork<V>.Identity) async -> V
  ) -> (SharedWork<V>, SharedWork<V>.Ticket, started: Bool) {
    if let running = slot, !running.isFinished, let ticket = running.join() {
      return (running, ticket, false)
    }
    let identity = SharedWork<V>.Identity()
    let work = SharedWork<V>(identity: identity) { await operation(identity) }
    slot = work
    // Fresh work has no members yet, so it can't be cancelled before this join.
    return (work, work.join()!, true)
  }

  private nonisolated func performFetch(_ feed: RefreshFeed) async -> FeedOutcome {
    guard await slots.acquire() else { return .cancelled }
    defer { slots.release() }
    if Task.isCancelled { return .cancelled }
    do {
      try await permits.withPermit(for: feed.url) { [refresher] in
        try Task.checkCancellation()
        try await refresher.refresh(feed)
      }
      return .success
    } catch {
      return Task.isCancelled || error is CancellationError ? .cancelled : .failure(classify(error))
    }
  }

  private func finishFetch(
    _ id: String, _ outcome: FeedOutcome, _ work: SharedWork<FeedOutcome>.Identity
  ) {
    finishedFetchCount += 1
    // Only evict our own entry (R2): a cancelled fetch that finishes late must not evict the
    // fetch that replaced it, or the next request would start a concurrent duplicate.
    if fetches[id]?.identity === work { fetches[id] = nil }
    var health = healthStore.health(for: id)
    switch outcome {
    case .success: tracker.recordSuccess(&health, at: now())
    case .failure(let cls): tracker.recordFailure(&health, cls, at: now())
    case .cancelled: return
    }
    healthStore.setHealth(health, for: id)
  }
}

extension RefreshReport {
  fileprivate mutating func record(_ id: String, _ outcome: RefreshCoordinator.FeedOutcome) {
    switch outcome {
    case .success: succeeded.insert(id)
    case .failure(let cls): failed[id] = cls
    case .cancelled: wasCancelled = true
    }
  }
}
