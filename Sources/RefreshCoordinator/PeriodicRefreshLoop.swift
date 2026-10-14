import Foundation

/// macOS "timer while open": refreshes with `.macTimer` every interval until the surrounding
/// task is cancelled (run it from the window's `.task {}`). Re-reads the interval each tick so
/// a Settings change applies on the next cycle. `manualOnly` returns immediately.
public struct PeriodicRefreshLoop: Sendable {
  private let coordinator: RefreshCoordinator
  private let interval: @Sendable () -> RefreshInterval
  private let sleep: @Sendable (TimeInterval) async throws -> Void

  public init(
    coordinator: RefreshCoordinator,
    interval: @escaping @Sendable () -> RefreshInterval,
    sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
      try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
  ) {
    self.coordinator = coordinator
    self.interval = interval
    self.sleep = sleep
  }

  public func run() async {
    while !Task.isCancelled, let seconds = interval().seconds {
      do { try await sleep(seconds) } catch { return }
      if Task.isCancelled { return }
      await coordinator.refresh(.macTimer)
    }
  }
}
