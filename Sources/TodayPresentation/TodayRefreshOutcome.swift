import Foundation

/// What one user refresh did, as Today needs it (AUR-48 PQ2). The app maps `RefreshReport` here.
public enum TodayRefreshOutcome: Equatable, Sendable {
  /// Every attempted feed refreshed (or nothing was due).
  case succeeded
  /// `failed` of the `attempted` feeds failed: some (partly failed) or all of them.
  case failed(failed: Int, attempted: Int)
  /// The refresh was cancelled before it finished: Today says nothing about it.
  case cancelled

  /// - Parameters:
  ///   - succeeded: feeds that refreshed.
  ///   - failed: feeds that failed.
  ///   - wasCancelled: the refresh stopped early; it wins over any failure count.
  public init(succeeded: Int, failed: Int, wasCancelled: Bool) {
    if wasCancelled {
      self = .cancelled
    } else if failed > 0 {
      self = .failed(failed: failed, attempted: succeeded + failed)
    } else {
      self = .succeeded
    }
  }
}

/// The banner Today shows after a pull where some or every feed failed (AUR-48 PQ2). It stays until
/// the next successful pull; Try Again pulls again (never a relaunch).
public struct TodayRefreshProblem: Equatable, Sendable {
  public var failed: Int
  public var attempted: Int

  public init(failed: Int, attempted: Int) {
    self.failed = failed
    self.attempted = attempted
  }

  /// Every attempted feed failed (offline, most likely), not just some.
  public var everyFeedFailed: Bool { failed >= attempted }

  public var message: String {
    everyFeedFailed ? TodayCopy.refreshFailedMessage : TodayCopy.refreshPartlyFailedMessage(failed: failed)
  }

  public var actionTitle: String { TodayCopy.tryAgain }
}
