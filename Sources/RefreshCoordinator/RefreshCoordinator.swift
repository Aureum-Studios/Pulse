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
/// - Automatic triggers (launch, background task, Mac timer) skip feeds in FeedHealth backoff;
///   user-initiated ones (pull-to-refresh, Retry Now) fetch them (`RefreshTrigger.isUserInitiated`,
///   AUR-71). A pull that joins an automatic batch then catches up the feeds that batch skipped,
///   and runs the post-refresh step again for them if it owes one of those fetches' step.
/// - A fetch's starter owes its post-refresh step. If the starter is cancelled while another
///   caller still waits, the fetch goes on and exactly one waiter that gets its result inherits
///   the step (AUR-75; which one depends on scheduling, so the step's trigger can vary). So a
///   written feed reaches the step whenever a caller still waiting saw it succeed; if every
///   caller cancels, no step runs for it, even if the refresher still wrote.
/// - `.firstRunFinished` (AUR-74) never starts a second batch either: one that joins a running
///   batch then fetches the library's feeds that batch didn't cover (added after it read the
///   feed list), the same way, and runs the step for them if it owes one of those fetches' step.
/// - Every fetch (batch, catch-up or Retry Now) takes one of `maxConcurrentFeeds` slots, then
///   runs inside the injected per-host `permits`.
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
    let (shared, ticket) = joinOrStart(&batch) { [self] _ in await self.runBatch(trigger) }
    guard var report = await shared.value(ticket) else {
      var cancelled = RefreshReport(trigger: trigger)
      cancelled.wasCancelled = true
      return cancelled
    }
    report.trigger = trigger
    // A pull that joined an automatic batch still owes the feeds that batch skipped (AUR-71).
    if trigger.isUserInitiated, !report.skippedForBackoff.isEmpty {
      await catchUpSkippedForBackoff(&report)
    }
    // First run's new feeds may postdate a batch it joined (AUR-74).
    if trigger == .firstRunFinished {
      await catchUpUncovered(&report)
    }
    return report
  }

  /// Fetches the feeds in the library that `report`'s batch neither fetched nor skipped (they
  /// were added after it read the feed list). Empty when this caller started the batch. The
  /// batch already ran its own step for the feeds it covered (in `runBatch`, whoever started or
  /// left it), so this runs the step once more, with a report holding only the caught-up feeds,
  /// only if it owes the step of at least one of those fetches: it started one, or inherited one
  /// from a starter that was cancelled (AUR-75). A fetch it merely joined leaves the step to that
  /// fetch's owner, so no feed's step runs twice.
  private func catchUpUncovered(_ report: inout RefreshReport) async {
    let covered = report.succeeded.union(report.failed.keys).union(report.skippedForBackoff)
    let uncovered = await feeds().filter { !covered.contains($0.id) }
    guard !uncovered.isEmpty else { return }
    let (caughtUp, owesStep) = await fetch(uncovered, for: report.trigger)
    if owesStep { await finish(caughtUp) }
    report.merge(uncovered: caughtUp)
  }

  /// A user-initiated caller that joined an automatic batch fetches the feeds that batch skipped
  /// for backoff. As with Retry Now, it runs the post-refresh step (with its own report holding
  /// only those feeds) only if it owes the step of at least one of those fetches.
  private func catchUpSkippedForBackoff(_ report: inout RefreshReport) async {
    let ids = report.skippedForBackoff
    let skipped = await feeds().filter { ids.contains($0.id) }
    let (caughtUp, owesStep) = await fetch(skipped, for: report.trigger)
    if owesStep { await finish(caughtUp) }
    report.merge(catchUp: caughtUp)
  }

  private func retry(_ id: String) async -> RefreshReport {
    let trigger = RefreshTrigger.retryNow(feedID: id)
    guard let feed = await feeds().first(where: { $0.id == id }) else {
      return RefreshReport(trigger: trigger)
    }
    let (report, owesStep) = await fetch([feed], for: trigger)
    // A Retry Now that joined another fetch (e.g. the batch's) leaves the step to its owner,
    // unless it inherits it from a starter that was cancelled (AUR-75), e.g. a cancelled batch.
    if owesStep { await finish(report) }
    return report
  }

  /// `trigger` is the one that started the batch; joiners re-stamp their own copy in `refresh`.
  private func runBatch(_ trigger: RefreshTrigger) async -> RefreshReport {
    let (report, _) = await fetch(await feeds(), for: trigger)
    await finish(report)
    return report
  }

  /// Fetches the `candidates` that are due for `trigger` through `fetchOnce`; the rest go to
  /// `skippedForBackoff`. FeedHealth decides due-ness: a user-initiated trigger ignores backoff.
  /// `owesStep` is false when this call owes the post-refresh step for none of its fetches.
  private func fetch(
    _ candidates: [RefreshFeed], for trigger: RefreshTrigger
  ) async -> (report: RefreshReport, owesStep: Bool) {
    var report = RefreshReport(trigger: trigger)
    var owesStep = false
    let at = now()
    var due: [RefreshFeed] = []
    for feed in candidates {
      let health = healthStore.health(for: feed.id)
      if tracker.isDue(health, at: at, userInitiated: trigger.isUserInitiated) {
        due.append(feed)
      } else {
        report.skippedForBackoff.insert(feed.id)
      }
    }
    await withTaskGroup(of: (String, FeedOutcome, Bool).self) { group in
      for feed in due {
        group.addTask { [self] in
          let (outcome, owes) = await self.fetchOnce(feed)
          return (feed.id, outcome, owes)
        }
      }
      for await (id, outcome, owes) in group {
        report.record(id, outcome)
        owesStep = owesStep || owes
      }
    }
    return (report, owesStep)
  }

  /// Post-refresh step (AUR-38). A cancelled refresh still runs it once at least one feed was
  /// written, so written items reach retention, the badge and widgets; one that wrote nothing skips.
  private func finish(_ report: RefreshReport) async {
    guard let afterRefresh, !(report.wasCancelled && report.succeeded.isEmpty) else { return }
    await afterRefresh.refreshDidFinish(report)
  }

  /// Joins the in-flight fetch of `feed` or starts one. Health is recorded once per fetch.
  /// `owesStep`: this call got the result and either started the fetch or inherited the step
  /// from a starter that was cancelled before it finished (AUR-75). A call cancelled before the
  /// fetch finished gets no result, even if the fetch finishes as it leaves, so it owes nothing:
  /// a fetch it started hands its step on.
  private func fetchOnce(_ feed: RefreshFeed) async -> (outcome: FeedOutcome, owesStep: Bool) {
    let (shared, ticket) = joinOrStart(&fetches[feed.id]) { [self] identity in
      let outcome = await self.performFetch(feed)
      await self.finishFetch(feed.id, outcome, identity)
      return outcome
    }
    guard let outcome = await shared.value(ticket) else { return (.cancelled, false) }
    return (outcome, shared.owesDuty(ticket))
  }

  /// Joins `slot`'s work if it's still joinable, else starts new work there and joins that (so
  /// this call is its starter). Synchronous, so nothing can cancel the work between choosing it
  /// and registering.
  private func joinOrStart<V: Sendable>(
    _ slot: inout SharedWork<V>?,
    _ operation: @escaping @Sendable (SharedWork<V>.Identity) async -> V
  ) -> (SharedWork<V>, SharedWork<V>.Ticket) {
    if let running = slot, !running.isFinished, let ticket = running.join() {
      return (running, ticket)
    }
    let identity = SharedWork<V>.Identity()
    let work = SharedWork<V>(identity: identity) { await operation(identity) }
    slot = work
    // Fresh work has no members yet, so it can't be cancelled before this join.
    return (work, work.join()!)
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

  /// Folds in the report of a catch-up that re-attempted this report's `skippedForBackoff`
  /// feeds: their results are added and only what the catch-up still skipped stays skipped.
  fileprivate mutating func merge(catchUp other: RefreshReport) {
    succeeded.formUnion(other.succeeded)
    failed.merge(other.failed) { _, new in new }
    skippedForBackoff = other.skippedForBackoff
    wasCancelled = wasCancelled || other.wasCancelled
  }

  /// Folds in the report of fetching feeds this report's batch never saw (AUR-74).
  fileprivate mutating func merge(uncovered other: RefreshReport) {
    succeeded.formUnion(other.succeeded)
    failed.merge(other.failed) { _, new in new }
    skippedForBackoff.formUnion(other.skippedForBackoff)
    wasCancelled = wasCancelled || other.wasCancelled
  }
}
