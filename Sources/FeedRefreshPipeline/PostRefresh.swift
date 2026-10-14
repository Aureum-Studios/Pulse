import Foundation
import RefreshCoordinator
import SyncStore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(os)
import os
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
    do {
      try await UNUserNotificationCenter.current().setBadgeCount(count)
    } catch {
      PostRefreshStep.log("Setting the unread badge failed", error)
    }
  }
}
#endif

/// The badge and widget ends of the post-refresh step, grouped so `makeCoordinator` takes one
/// parameter. Defaults set no badge and reload no widgets.
public struct PostRefreshDependencies: Sendable {
  public var badge: any UnreadBadgeSetting
  public var widgets: any WidgetBridging

  public init(
    badge: any UnreadBadgeSetting = NoUnreadBadge(),
    widgets: any WidgetBridging = NoWidgetBridge()
  ) {
    self.badge = badge
    self.widgets = widgets
  }

  /// What the app uses: the system badge (needs an app bundle, so not for package tests).
  public static var app: PostRefreshDependencies {
    #if canImport(UserNotifications)
    PostRefreshDependencies(badge: SystemUnreadBadge())
    #else
    PostRefreshDependencies()
    #endif
  }
}

/// AUR-38 post-refresh step: retention + badge count through SyncStore, then the badge (0 when
/// the user turned it off, so a stale count is cleared) and the widget hand-off.
public struct PostRefreshStep: RefreshCompletionHandling {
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
    // A maintenance failure is logged and leaves the badge alone; written items still reach widgets.
    do {
      switch try await maintenance.run(at: now()).badge {
      case .off: await badge.setUnreadBadge(0)
      case .count(let n): await badge.setUnreadBadge(n)
      }
    } catch {
      Self.log("Post-refresh maintenance failed", error)
    }
    await widgets.refreshDidWrite()
  }

  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "refresh")
  #endif

  static func log(_ message: String, _ error: any Error) {
    #if canImport(os)
    logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
    #endif
  }
}
