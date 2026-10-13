#if os(macOS)
import Foundation

/// macOS "system background activity where available": `NSBackgroundActivityScheduler` runs a
/// `.backgroundTask` refresh at roughly the chosen interval (the system picks the moment; the
/// interval is a request). Pair with `PeriodicRefreshLoop` for the timer while a window is open.
@MainActor
public final class MacBackgroundActivityRefresh {
  private var scheduler: NSBackgroundActivityScheduler?
  private let coordinator: RefreshCoordinator

  public init(coordinator: RefreshCoordinator) {
    self.coordinator = coordinator
  }

  /// Starts (or restarts with a new interval). `manualOnly` just stops. A fresh scheduler is
  /// created each time: one isn't reusable after `invalidate()`.
  public func start(interval: RefreshInterval) {
    stop()
    guard let seconds = interval.seconds else { return }
    let scheduler = NSBackgroundActivityScheduler(identifier: RefreshTaskIdentifier.value)
    scheduler.repeats = true
    scheduler.interval = seconds
    scheduler.tolerance = seconds / 4
    scheduler.qualityOfService = .utility
    let coordinator = self.coordinator
    let deferral = DeferralCheck(scheduler)
    scheduler.schedule { completion in
      let done = ActivityCompletion(completion)
      if deferral.shouldDefer {
        done.call(.deferred)
        return
      }
      Task {
        await coordinator.refresh(.backgroundTask)
        done.call(.finished)
      }
    }
    self.scheduler = scheduler
  }

  public func stop() {
    scheduler?.invalidate()
    scheduler = nil
  }
}

/// `NSBackgroundActivityScheduler` isn't `Sendable`; `shouldDefer` is meant to be read from the
/// activity block. Weak, so the block doesn't keep an invalidated scheduler alive.
private final class DeferralCheck: @unchecked Sendable {
  private weak var scheduler: NSBackgroundActivityScheduler?
  init(_ scheduler: NSBackgroundActivityScheduler) { self.scheduler = scheduler }
  var shouldDefer: Bool { scheduler?.shouldDefer ?? false }
}

/// The scheduler's completion handler isn't `Sendable`; it may be called from any thread, once.
private final class ActivityCompletion: @unchecked Sendable {
  private let handler: NSBackgroundActivityScheduler.CompletionHandler
  init(_ handler: @escaping NSBackgroundActivityScheduler.CompletionHandler) { self.handler = handler }
  func call(_ result: NSBackgroundActivityScheduler.Result) { handler(result) }
}
#endif
