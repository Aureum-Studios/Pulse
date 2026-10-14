import Foundation
import RefreshCoordinator
import SyncStore
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Sets the app icon's unread badge. Driven only by local refresh results; Pulse sends no push.
public protocol UnreadBadgeSetting: Sendable {
  func setUnreadBadge(_ count: Int) async
}

/// The WidgetBridge hand-off point: called once refresh results are in SyncStore. Widgets read
/// the store themselves, so this only tells them to reload.
public protocol WidgetBridging: Sendable {
  func refreshDidWrite() async
}

/// Until a widget extension exists there is nothing to reload.
public struct NoWidgetBridge: WidgetBridging {
  public init() {}
  public func refreshDidWrite() async {}
}

/// No badge (tests, previews, platforms without UserNotifications).
public struct NoUnreadBadge: UnreadBadgeSetting {
  public init() {}
  public func setUnreadBadge(_ count: Int) async {}
}

#if canImport(UserNotifications)
/// `UNUserNotificationCenter.setBadgeCount` (iOS 17 / macOS 14). Best effort: without badge
/// authorization the call fails and the badge simply stays as it was.
public struct SystemUnreadBadge: UnreadBadgeSetting {
  public init() {}
  public func setUnreadBadge(_ count: Int) async {
    try? await UNUserNotificationCenter.current().setBadgeCount(count)
  }
}
#endif

/// AUR-38 post-refresh step: retention + badge count through SyncStore, then the badge (0 when
/// the user turned it off, so a stale count is cleared) and the widget hand-off.
public struct SyncStorePostRefresh: RefreshCompletionHandling {
  private let maintenance: any PostRefreshMaintaining
  private let badge: any UnreadBadgeSetting
  private let widgets: any WidgetBridging
  private let now: @Sendable () -> Date

  public init(
    maintenance: any PostRefreshMaintaining,
    badge: any UnreadBadgeSetting,
    widgets: any WidgetBridging,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.maintenance = maintenance
    self.badge = badge
    self.widgets = widgets
    self.now = now
  }

  public func refreshDidFinish(_ report: RefreshReport) async {
    // A maintenance failure leaves the badge alone; written items still reach widgets.
    if let result = try? await maintenance.runPostRefreshMaintenance(at: now()) {
      await badge.setUnreadBadge(result.unreadBadgeCount ?? 0)
    }
    await widgets.refreshDidWrite()
  }

  /// The platform badge where one exists. Use from the app only (needs an app bundle).
  public static var systemBadge: any UnreadBadgeSetting {
    #if canImport(UserNotifications)
    SystemUnreadBadge()
    #else
    NoUnreadBadge()
    #endif
  }
}
