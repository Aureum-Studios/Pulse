import Foundation
import SwiftData

/// What the post-refresh pass did (AUR-38).
public struct PostRefreshMaintenanceResult: Sendable, Equatable {
  /// Items the retention pass demoted to reference-only.
  public var demotedItemIDs: [String]
  /// Unread count for the app badge, or `nil` when the user turned the badge off.
  public var unreadBadgeCount: Int?

  public init(demotedItemIDs: [String] = [], unreadBadgeCount: Int? = nil) {
    self.demotedItemIDs = demotedItemIDs
    self.unreadBadgeCount = unreadBadgeCount
  }
}

/// Local work that follows a refresh: retention, then the badge count. Device-local only.
public protocol PostRefreshMaintaining: Sendable {
  func runPostRefreshMaintenance(at now: Date) async throws -> PostRefreshMaintenanceResult
}

extension FeedLibraryWriter: PostRefreshMaintaining {
  /// Runs ``ContentRetention/run(in:now:storagePressure:)`` on this writer's context, then counts
  /// unread items (after demotion, which never changes read state) if `showUnreadBadge` is on.
  /// No Settings row means defaults, so the badge follows ``Settings/defaultShowUnreadBadge``.
  public func runPostRefreshMaintenance(at now: Date) throws -> PostRefreshMaintenanceResult {
    let retention = try ContentRetention.run(in: modelContext, now: now)
    let showBadge = try SyncStoreSchema.existingSettings(in: modelContext)?.showUnreadBadge
      ?? Settings.defaultShowUnreadBadge
    var badgeCount: Int?
    if showBadge { badgeCount = try UnreadQueries.unreadCount(in: modelContext) }
    return PostRefreshMaintenanceResult(demotedItemIDs: retention.demotedItemIDs, unreadBadgeCount: badgeCount)
  }
}
