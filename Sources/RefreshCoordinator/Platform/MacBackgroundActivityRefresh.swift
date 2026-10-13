#if os(macOS)
import Foundation

/// macOS "system background activity where available": `NSBackgroundActivityScheduler` runs a
/// `.backgroundTask` batch at roughly the chosen interval (the system picks the moment; the
/// interval is a request). Pair with `PeriodicRefreshLoop` for the timer while a window is open.
public final class MacBackgroundActivityRefresh: @unchecked Sendable {
  private let scheduler: NSBackgroundActivityScheduler
  private let coordinator: RefreshCoordinator

  public init(coordinator: RefreshCoordinator, identifier: String = "studios.aureum.pulse.refresh") {
    self.coordinator = coordinator
    self.scheduler = NSBackgroundActivityScheduler(identifier: identifier)
  }

  /// Starts (or restarts with a new interval). `manualOnly` just stops.
  public func start(interval: RefreshInterval) {
    scheduler.invalidate()
    guard let seconds = interval.seconds else { return }
    scheduler.repeats = true
    scheduler.interval = seconds
    scheduler.tolerance = seconds / 4
    scheduler.qualityOfService = .utility
    let coordinator = self.coordinator
    scheduler.schedule { completion in
      Task {
        await coordinator.refresh(.backgroundTask)
        completion(.finished)
      }
    }
  }

  public func stop() { scheduler.invalidate() }
}
#endif
