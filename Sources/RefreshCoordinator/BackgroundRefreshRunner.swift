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
/// 1. ask the OS for the next run (interval is only a request: earliest begin date),
/// 2. run a `.backgroundTask` batch, cancelled if the OS expires the task,
/// 3. complete exactly once; success unless expired (individual feed failures don't fail it).
public struct BackgroundRefreshRunner: Sendable {
  private let coordinator: RefreshCoordinator
  private let scheduler: any BackgroundRefreshScheduling
  private let interval: @Sendable () -> RefreshInterval
  private let now: @Sendable () -> Date

  public init(
    coordinator: RefreshCoordinator,
    scheduler: any BackgroundRefreshScheduling,
    interval: @escaping @Sendable () -> RefreshInterval,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.coordinator = coordinator
    self.scheduler = scheduler
    self.interval = interval
    self.now = now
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
    try? scheduleNext()
    let coordinator = self.coordinator
    let work = Task { await coordinator.refresh(.backgroundTask) }
    task.setExpirationHandler { work.cancel() }
    let report = await work.value
    task.setTaskCompleted(success: !report.wasCancelled)
  }
}
