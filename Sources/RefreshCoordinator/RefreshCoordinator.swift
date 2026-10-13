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
  private let slots: FetchSlots
  private var batch: SharedWork<RefreshReport>?
  private var fetches: [String: SharedWork<FeedOutcome>] = [:]

  public init(
    feeds: @escaping @Sendable () async -> [RefreshFeed],
    refresher: any FeedRefreshing,
    healthStore: any RefreshHealthStoring,
    tracker: FeedHealthTracker = FeedHealthTracker(),
    configuration: Configuration = Configuration(),
    classify: @escaping @Sendable (any Error) -> FeedFailureClass = { _ in .other },
    permits: any RefreshPermitting = UnlimitedRefreshPermits(),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.feeds = feeds
    self.refresher = refresher
    self.healthStore = healthStore
    self.tracker = tracker
    self.classify = classify
    self.permits = permits
    self.now = now
    self.slots = FetchSlots(configuration.maxConcurrentFeeds)
  }

  /// Refreshes due feeds for `trigger`. Never throws; inspect the report for per-feed results.
  /// The report always carries the caller's own `trigger`.
  @discardableResult
  public func refresh(_ trigger: RefreshTrigger) async -> RefreshReport {
    if case .retryNow(let id) = trigger {
      return await retry(id)
    }
    let shared: SharedWork<RefreshReport>
    if let running = batch, !running.isCancelled, !running.isFinished {
      shared = running
    } else {
      shared = SharedWork { [self] in await self.runBatch() }
      batch = shared
    }
    guard var report = await shared.value() else {
      var cancelled = RefreshReport(trigger: trigger)
      cancelled.wasCancelled = true
      return cancelled
    }
    report.trigger = trigger
    return report
  }

  private func retry(_ id: String) async -> RefreshReport {
    var report = RefreshReport(trigger: .retryNow(feedID: id))
    guard let feed = await feeds().first(where: { $0.id == id }) else { return report }
    // User-initiated: FeedHealth decides that backoff doesn't apply.
    guard tracker.isDue(healthStore.health(for: id), at: now(), userInitiated: true) else {
      report.skippedForBackoff = [id]
      return report
    }
    report.record(id, await fetchOnce(feed))
    return report
  }

  private func runBatch() async -> RefreshReport {
    var report = RefreshReport(trigger: .launch)
    let at = now()
    var due: [RefreshFeed] = []
    for feed in await feeds() {
      if tracker.isDue(healthStore.health(for: feed.id), at: at) {
        due.append(feed)
      } else {
        report.skippedForBackoff.insert(feed.id)
      }
    }
    await withTaskGroup(of: (String, FeedOutcome).self) { group in
      for feed in due {
        group.addTask { [self] in (feed.id, await self.fetchOnce(feed)) }
      }
      for await (id, outcome) in group {
        report.record(id, outcome)
      }
    }
    return report
  }

  /// Joins the in-flight fetch of `feed` or starts one. Health is recorded once per fetch.
  private func fetchOnce(_ feed: RefreshFeed) async -> FeedOutcome {
    let shared: SharedWork<FeedOutcome>
    if let running = fetches[feed.id], !running.isCancelled, !running.isFinished {
      shared = running
    } else {
      shared = SharedWork { [self] in
        let outcome = await self.performFetch(feed)
        await self.finishFetch(feed.id, outcome)
        return outcome
      }
      fetches[feed.id] = shared
    }
    return await shared.value() ?? .cancelled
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

  private func finishFetch(_ id: String, _ outcome: FeedOutcome) {
    fetches[id] = nil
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
