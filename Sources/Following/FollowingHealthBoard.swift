import FeedHealth
import Foundation
import Observation

/// Health flags for the Following grid and feed detail (AUR-49). Health is device-local and lives
/// in the refresh coordinator's store, not SwiftData, so the board reads it through `health` and
/// views redraw when the store reports a write (`healthDidChange`). The tracker decides what
/// counts as a problem (the same threshold as the refresh banner).
@MainActor
@Observable
public final class FollowingHealthBoard {
  /// Bumped by each health write; internal so tests can see it change.
  private(set) var revision = 0
  @ObservationIgnored private let health: @Sendable (String) -> FeedHealth
  @ObservationIgnored private let tracker: FeedHealthTracker

  public init(tracker: FeedHealthTracker = FeedHealthTracker(), health: @escaping @Sendable (String) -> FeedHealth) {
    self.tracker = tracker
    self.health = health
  }

  /// `nil` while the feed updates fine or hasn't failed enough times to flag.
  public func problem(for feedID: String) -> FollowingProblem? {
    _ = revision
    return FollowingProblem(health: health(feedID), tracker: tracker)
  }

  public func healthDidChange() { revision &+= 1 }
}
