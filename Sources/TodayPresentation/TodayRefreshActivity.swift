import Observation

/// Whether a refresh the Today screen should wait for is running (AUR-48): the refresh of feeds
/// just added, by first run (AUR-74) or by Today's Add Feeds, which has no progress UI of its own. While it runs
/// and Today has nothing to show, Today shows its loading state (with the refresh hint) instead of
/// an empty state. Overlapping runs are counted, so it stays running until the last one ends.
@MainActor
@Observable
public final class TodayRefreshActivity {
  public private(set) var isRunning = false
  @ObservationIgnored private var running = 0

  public init() {}

  /// Runs `work`, marked as running until it returns.
  public func run(_ work: @MainActor () async -> Void) async {
    begin()
    defer { end() }
    await work()
  }

  /// Starts `work` in a task, already marked as running when this returns.
  @discardableResult
  public func track(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    begin()
    return Task { @MainActor in
      defer { self.end() }
      await work()
    }
  }

  private func begin() {
    running += 1
    isRunning = true
  }

  private func end() {
    running -= 1
    isRunning = running > 0
  }
}
