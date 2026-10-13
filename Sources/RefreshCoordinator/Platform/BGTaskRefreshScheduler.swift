#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
import Foundation

/// iOS/iPadOS glue. Add `identifier` to Info.plist `BGTaskSchedulerPermittedIdentifiers` and
/// enable the "Background fetch" background mode. Call `register(runner:)` before the app
/// finishes launching, then `runner.scheduleNext()`.
public struct BGTaskRefreshScheduler: BackgroundRefreshScheduling {
  public static let identifier = "studios.aureum.pulse.refresh"

  public init() {}

  public func submit(earliestBeginDate: Date) throws {
    let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
    request.earliestBeginDate = earliestBeginDate
    try BGTaskScheduler.shared.submit(request)
  }

  public func cancelPending() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
  }

  @discardableResult
  public static func register(runner: BackgroundRefreshRunner) -> Bool {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
      guard let task = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      let wrapped = BGAppRefreshTaskAdapter(task)
      Task { await runner.handle(wrapped) }
    }
  }
}

final class BGAppRefreshTaskAdapter: BackgroundRefreshTask, @unchecked Sendable {
  private let task: BGAppRefreshTask
  private let lock = NSLock()
  private var completed = false
  init(_ task: BGAppRefreshTask) { self.task = task }
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
    task.expirationHandler = handler
  }
  func setTaskCompleted(success: Bool) {
    let first = lock.withLock { () -> Bool in
      defer { completed = true }
      return !completed
    }
    if first { task.setTaskCompleted(success: success) }
  }
}
#endif
