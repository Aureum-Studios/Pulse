import Foundation

/// Launch-scoped target for the OS background-refresh handler (AUR-72). iOS only accepts the
/// `BGTaskScheduler` registration before launch finishes, but the runner needs the library store,
/// which may fail to open at launch and open later from the error screen's Try Again. So the app
/// registers this forwarder once, unconditionally, and attaches the session's runner once one
/// exists. A task that arrives with nothing attached (failed launch) completes with
/// `success: false` instead of running.
public final class BackgroundRefreshForwarder: @unchecked Sendable {
  private let lock = NSLock()
  private var runner: BackgroundRefreshRunner?

  public init() {}

  /// Called when a session with a working store exists (at launch or after Try Again).
  public func attach(_ runner: BackgroundRefreshRunner) {
    lock.withLock { self.runner = runner }
  }

  public func handle(_ task: any BackgroundRefreshTask) async {
    guard let runner = lock.withLock({ self.runner }) else {
      task.setTaskCompleted(success: false)
      return
    }
    await runner.handle(task)
  }
}
