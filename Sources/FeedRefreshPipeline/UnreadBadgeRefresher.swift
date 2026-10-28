import Foundation
import SwiftData
import SyncStore
#if canImport(os)
import os
#endif

/// Updates the app badge between refreshes (AUR-52): when the Settings toggle changes and after
/// list edits (read, hide) change the unread count. Uses the same rule as the post-refresh step
/// (`.off` when `Settings.showUnreadBadge` is false, else `.count` of unread items) and the same
/// `UnreadBadgeSetting`, so the app's once-per-process permission prompt is shared: turning the
/// badge on may prompt; turning it off never does.
@MainActor
public final class UnreadBadgeRefresher {
  private let context: ModelContext
  private let badge: any UnreadBadgeSetting
  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "badge")
  #endif

  public init(context: ModelContext, badge: any UnreadBadgeSetting) {
    self.context = context
    self.badge = badge
  }

  /// Saves the synced setting, then applies it at once. A failed save throws (rolled back) and
  /// leaves the badge alone.
  public func setShowUnreadBadge(_ show: Bool) async throws {
    do {
      try SyncStoreSchema.settings(in: context).showUnreadBadge = show
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    await libraryDidChange()
  }

  /// Recomputes and applies the badge. Failures are logged and leave the badge as it was.
  public func libraryDidChange() async {
    do {
      await badge.apply(try currentUpdate())
    } catch {
      #if canImport(os)
      Self.logger.error("Badge recount failed: \(String(describing: error), privacy: .public)")
      #endif
    }
  }

  private func currentUpdate() throws -> UnreadBadgeUpdate {
    let show = try SyncStoreSchema.existingSettings(in: context)?.showUnreadBadge ?? Settings.defaultShowUnreadBadge
    return show ? .count(try UnreadQueries.unreadCount(in: context)) : .off
  }
}
