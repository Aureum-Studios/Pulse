import Foundation

/// The bits of an OS background task the runner touches (`BGAppRefreshTask` on iOS).
public protocol BackgroundRefreshTask: AnyObject, Sendable {
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void)
  func setTaskCompleted(success: Bool)
}

/// Submits / cancels the OS request for the next background refresh (`BGTaskScheduler`).
public protocol BackgroundRefreshScheduling: Sendable {
  func submit(earliestBeginDate: Date) throws
  func cancelPending()
}

/// Platform-neutral body of the background-refresh handler, so it is testable on Linux:
/// 1. ask the OS for the next run (interval is only a request: earliest begin date); a submit
///    error goes to `onScheduleError` instead of being swallowed,
/// 2. run a `.backgroundTask` refresh (joining a running batch if there is one),
/// 3. complete exactly once: `false` straight from the expiration handler (even while the
///    shared batch keeps running for other callers), otherwise `true` when the refresh ends.
///    Individual feed failures don't fail the task.
public struct BackgroundRefreshRunner: Sendable {
  private let coordinator: RefreshCoordinator
  private let scheduler: any BackgroundRefreshScheduling
  private let interval: @Sendable () -> RefreshInterval
  private let now: @Sendable () -> Date
  private let onScheduleError: @Sendable (any Error) -> Void

  public init(
    coordinator: RefreshCoordinator,
    scheduler: any BackgroundRefreshScheduling,
    interval: @escaping @Sendable () -> RefreshInterval,
    now: @escaping @Sendable () -> Date = { Date() },
    onScheduleError: @escaping @Sendable (any Error) -> Void = { _ in }
  ) {
    self.coordinator = coordinator
    self.scheduler = scheduler
    self.interval = interval
    self.now = now
    self.onScheduleError = onScheduleError
  }

  /// Call at launch, when the interval setting changes, and from each background run.
  public func scheduleNext() throws {
    guard let date = interval().earliestBeginDate(after: now()) else {
      scheduler.cancelPending()
      return
    }
    try scheduler.submit(earliestBeginDate: date)
  }

  public func handle(_ task: any BackgroundRefreshTask) async {
    do { try scheduleNext() } catch { onScheduleError(error) }
    let completion = CompleteOnce(task)
    let coordinator = self.coordinator
    let work = Task { await coordinator.refresh(.backgroundTask) }
    task.setExpirationHandler {
      work.cancel()
      completion.complete(success: false)
    }
    let report = await work.value
    completion.complete(success: !report.wasCancelled)
  }
}

private final class CompleteOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false
  private let task: any BackgroundRefreshTask
  init(_ task: any BackgroundRefreshTask) { self.task = task }
  func complete(success: Bool) {
    let first = lock.withLock { () -> Bool in
      defer { done = true }
      return !done
    }
    if first { task.setTaskCompleted(success: success) }
  }
}
