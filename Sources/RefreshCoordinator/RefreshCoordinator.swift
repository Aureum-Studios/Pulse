import FeedHealth
import Foundation

/// Runs refresh batches for every trigger with bounded concurrency and per-feed failure
/// isolation (stories 92–95, 98–99).
///
/// - At most `maxConcurrentFeeds` feeds are in flight; each fetch also runs inside `permit`,
///   which the app wires to FeedFetching's `PerHostConcurrencyLimiter.withPermit(for:operation:)`
///   so one host is never hammered.
/// - A feed that throws is recorded in FeedHealth and the batch continues.
/// - Overlapping triggers coalesce: a second caller awaits the batch already running.
/// - Cancelling the calling task (e.g. BGTask expiration) stops unstarted feeds; feeds cut off
///   by cancellation are not counted as failures.
public actor RefreshCoordinator {
  public typealias Permit = @Sendable (URL, @Sendable () async -> Void) async -> Void

  public struct Configuration: Sendable, Equatable {
    public var maxConcurrentFeeds: Int
    public init(maxConcurrentFeeds: Int = 6) {
      self.maxConcurrentFeeds = max(1, maxConcurrentFeeds)
    }
  }

  private let feeds: @Sendable () async -> [RefreshFeed]
  private let refresher: any FeedRefreshing
  private let healthStore: any RefreshHealthStoring
  private let tracker: FeedHealthTracker
  private let configuration: Configuration
  private let classify: @Sendable (any Error) -> FeedFailureClass
  private let permit: Permit
  private let now: @Sendable () -> Date
  private var inFlight: Task<RefreshReport, Never>?

  public init(
    feeds: @escaping @Sendable () async -> [RefreshFeed],
    refresher: any FeedRefreshing,
    healthStore: any RefreshHealthStoring,
    tracker: FeedHealthTracker = FeedHealthTracker(),
    configuration: Configuration = Configuration(),
    classify: @escaping @Sendable (any Error) -> FeedFailureClass = { _ in .other },
    permit: Permit? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.feeds = feeds
    self.refresher = refresher
    self.healthStore = healthStore
    self.tracker = tracker
    self.configuration = configuration
    self.classify = classify
    self.permit = permit ?? { _, operation in await operation() }
    self.now = now
  }

  /// Refreshes due feeds for `trigger`. Never throws; inspect the report for per-feed results.
  @discardableResult
  public func refresh(_ trigger: RefreshTrigger) async -> RefreshReport {
    if case .retryNow = trigger {
      // Targeted and user-initiated: don't coalesce into (or block) a full batch.
      return await withTaskCancellationHandler {
        await runBatch(trigger)
      } onCancel: {}
    }
    if let running = inFlight {
      return await running.value
    }
    let task = Task { await self.runBatch(trigger) }
    inFlight = task
    let report = await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    inFlight = nil
    return report
  }

  private func runBatch(_ trigger: RefreshTrigger) async -> RefreshReport {
    var report = RefreshReport(trigger: trigger)
    let at = now()
    var due: [RefreshFeed] = []
    for feed in await feeds() {
      switch trigger {
      case .retryNow(let id):
        if feed.id == id { due.append(feed) }
      default:
        if tracker.isDue(healthStore.health(for: feed.id), at: at) {
          due.append(feed)
        } else {
          report.skippedForBackoff.insert(feed.id)
        }
      }
    }

    enum Outcome: Sendable { case success, failure(FeedFailureClass), cancelled }
    let refresher = self.refresher
    let permit = self.permit
    let classify = self.classify

    await withTaskGroup(of: (String, Outcome).self) { group in
      var pending = due[...]
      func startNext() -> Bool {
        guard !Task.isCancelled, let feed = pending.popFirst() else { return false }
        group.addTask {
          let box = OutcomeBox()
          await permit(feed.url) {
            if Task.isCancelled { box.set(.cancelled); return }
            do {
              try await refresher.refresh(feed)
              box.set(.success)
            } catch {
              box.set(Task.isCancelled || error is CancellationError ? .cancelled : .failure(classify(error)))
            }
          }
          return (feed.id, box.get() ?? .cancelled)
        }
        return true
      }
      for _ in 0..<configuration.maxConcurrentFeeds where !startNext() { break }
      while let (id, outcome) = await group.next() {
        let finishedAt = now()
        var health = healthStore.health(for: id)
        switch outcome {
        case .success:
          tracker.recordSuccess(&health, at: finishedAt)
          healthStore.setHealth(health, for: id)
          report.succeeded.insert(id)
        case .failure(let cls):
          tracker.recordFailure(&health, cls, at: finishedAt)
          healthStore.setHealth(health, for: id)
          report.failed[id] = cls
        case .cancelled:
          report.wasCancelled = true
        }
        _ = startNext()
      }
      if !pending.isEmpty { report.wasCancelled = true }

      final class OutcomeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Outcome?
        func set(_ v: Outcome) { lock.withLock { value = v } }
        func get() -> Outcome? { lock.withLock { value } }
      }
    }
    return report
  }
}
