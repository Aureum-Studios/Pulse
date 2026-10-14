import Foundation
import SwiftData

/// What the app badge should show after a refresh.
public enum UnreadBadgeUpdate: Sendable, Equatable {
  /// The user turned the badge off (`Settings.showUnreadBadge == false`).
  case off
  case count(Int)
}

/// What the post-refresh pass did (AUR-38).
public struct PostRefreshMaintenanceResult: Sendable, Equatable {
  /// Items the retention pass demoted to reference-only.
  public var demotedItemIDs: [String]
  public var badge: UnreadBadgeUpdate

  public init(demotedItemIDs: [String] = [], badge: UnreadBadgeUpdate) {
    self.demotedItemIDs = demotedItemIDs
    self.badge = badge
  }
}

/// Local work that follows a refresh: retention, then the badge count. Device-local only.
public protocol PostRefreshMaintaining: Sendable {
  func run(at now: Date) async throws -> PostRefreshMaintenanceResult
}

/// SwiftData implementation of the post-refresh pass (AUR-38), separate from
/// `FeedLibraryWriter` so the writer only persists fetched content.
@ModelActor
public actor PostRefreshMaintenance: PostRefreshMaintaining {
  /// Runs ``ContentRetention/run(in:now:storagePressure:)`` (starred / saved exempt), then counts
  /// unread items if `showUnreadBadge` is on. Demotion never changes read state, so the order is
  /// safe. No Settings row means defaults (``Settings/defaultShowUnreadBadge``).
  public func run(at now: Date) throws -> PostRefreshMaintenanceResult {
    let retention = try ContentRetention.run(in: modelContext, now: now)
    let showBadge = try SyncStoreSchema.existingSettings(in: modelContext)?.showUnreadBadge
      ?? Settings.defaultShowUnreadBadge
    var badge = UnreadBadgeUpdate.off
    if showBadge { badge = .count(try UnreadQueries.unreadCount(in: modelContext)) }
    return PostRefreshMaintenanceResult(demotedItemIDs: retention.demotedItemIDs, badge: badge)
  }
}
