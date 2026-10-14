#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
import Foundation

/// iOS/iPadOS glue. `RefreshTaskIdentifier.value` is listed in Info.plist
/// `BGTaskSchedulerPermittedIdentifiers` and the app has the `fetch` background mode
/// (project.yml). Call `register(runner:)` before the app finishes launching (App.init), then
/// `runner.scheduleNext()`.
public struct BGTaskRefreshScheduler: BackgroundRefreshScheduling {
  public init() {}

  public func submit(earliestBeginDate: Date) throws {
    let request = BGAppRefreshTaskRequest(identifier: RefreshTaskIdentifier.value)
    request.earliestBeginDate = earliestBeginDate
    try BGTaskScheduler.shared.submit(request)
  }

  public func cancelPending() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: RefreshTaskIdentifier.value)
  }

  @discardableResult
  public static func register(runner: BackgroundRefreshRunner) -> Bool {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: RefreshTaskIdentifier.value, using: nil) { task in
      let wrapped = BGTaskAdapter(task)
      Task { await runner.handle(wrapped) }
    }
  }
}

/// `BGTask` isn't Sendable; the scheduler allows calling it from any thread.
final class BGTaskAdapter: BackgroundRefreshTask, @unchecked Sendable {
  private let task: BGTask
  init(_ task: BGTask) { self.task = task }
  func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
    task.expirationHandler = handler
  }
  func setTaskCompleted(success: Bool) {
    task.setTaskCompleted(success: success)  // runner guarantees exactly once
  }
}
#endif
