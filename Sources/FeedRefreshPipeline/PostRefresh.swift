import Foundation
import RefreshCoordinator
import SyncStore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(os)
import os
#endif

/// Applies a post-refresh badge update to the app icon. Driven only by local refresh results;
/// Pulse sends no push.
public protocol UnreadBadgeSetting: Sendable {
  func apply(_ update: UnreadBadgeUpdate) async
}

/// The WidgetBridge hand-off point: called once refresh results are in SyncStore. Production is
/// `TodayWidgetBridge` (AUR-55, see `FeedRefreshPipeline.appWidgetHandOff(container:appGroupEntitled:appGroupStore:)`): it writes
/// the Today snapshot to the app group and reloads the widget's timelines. Widgets never read the
/// library or fetch feeds themselves.
public protocol WidgetBridging: Sendable {
  func refreshDidWrite() async
}

/// No widget hand-off (package tests by default, or when the app group is unreachable).
public struct NoWidgetBridge: WidgetBridging {
  public init() {}
  public func refreshDidWrite() async {}
}

/// No badge (tests, previews, platforms without UserNotifications).
public struct NoUnreadBadge: UnreadBadgeSetting {
  public init() {}
  public func apply(_ update: UnreadBadgeUpdate) async {}
}

/// Badge permission as far as the badge is concerned.
public enum BadgeAuthorization: Sendable, Equatable {
  case notDetermined, denied, authorized
}

/// The slice of the notification center the badge needs. Injected so package tests never touch
/// UserNotifications (it requires an app bundle).
public protocol BadgeNotificationCenter: Sendable {
  func badgeAuthorization() async -> BadgeAuthorization
  /// Shows the system prompt for `.badge`; true when granted.
  func requestBadgeAuthorization() async throws -> Bool
  func setBadgeCount(_ count: Int) async throws
}

/// Sets the badge, asking for `.badge` permission lazily: the first time a count would be shown
/// while the setting is on, and at most once per process. Denied (or a declined / failed prompt)
/// means no prompt again and no badge. `.off` clears the badge only if already authorized, so
/// turning the badge off never prompts. Failures are logged, never thrown.
public actor AuthorizingUnreadBadge: UnreadBadgeSetting {
  private let center: any BadgeNotificationCenter
  private var hasRequested = false
  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "badge")
  #endif

  public init(center: any BadgeNotificationCenter) {
    self.center = center
  }

  public func apply(_ update: UnreadBadgeUpdate) async {
    switch update {
    case .off:
      guard await center.badgeAuthorization() == .authorized else { return }
      await set(0)
    case .count(let n):
      guard await authorize() else { return }
      await set(n)
    }
  }

  private func authorize() async -> Bool {
    switch await center.badgeAuthorization() {
    case .authorized: return true
    case .denied: return false
    case .notDetermined:
      guard !hasRequested else { return false }
      hasRequested = true
      do {
        return try await center.requestBadgeAuthorization()
      } catch {
        Self.log("Badge authorization request failed", error)
        return false
      }
    }
  }

  private static func log(_ message: String, _ error: any Error) {
    #if canImport(os)
    logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
    #endif
  }

  private func set(_ count: Int) async {
    do {
      try await center.setBadgeCount(count)
    } catch {
      Self.log("Setting the unread badge failed", error)
    }
  }
}

#if canImport(UserNotifications)
/// `UNUserNotificationCenter` (badge APIs need iOS 17 / macOS 14, the package minimum).
public struct SystemBadgeNotificationCenter: BadgeNotificationCenter {
  public init() {}

  public func badgeAuthorization() async -> BadgeAuthorization {
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    if settings.authorizationStatus == .notDetermined { return .notDetermined }
    return settings.badgeSetting == .enabled ? .authorized : .denied
  }

  public func requestBadgeAuthorization() async throws -> Bool {
    try await UNUserNotificationCenter.current().requestAuthorization(options: [.badge])
  }

  public func setBadgeCount(_ count: Int) async throws {
    try await UNUserNotificationCenter.current().setBadgeCount(count)
  }
}
#endif

/// The badge and widget ends of the post-refresh step, grouped so `makeCoordinator` takes one
/// parameter. Defaults set no badge and reload no widgets.
public struct PostRefreshDependencies: Sendable {
  public var badge: any UnreadBadgeSetting
  public var widgets: any WidgetBridging
  /// When set, "last refreshed" is recorded after the step (AUR-41 Settings). Nil in package
  /// tests by default; the app passes its UserDefaults-backed store explicitly.
  public var lastRefresh: (any LastRefreshStoring)?

  public init(
    badge: any UnreadBadgeSetting = NoUnreadBadge(),
    widgets: any WidgetBridging = NoWidgetBridge(),
    lastRefresh: (any LastRefreshStoring)? = nil
  ) {
    self.badge = badge
    self.widgets = widgets
    self.lastRefresh = lastRefresh
  }

  /// What the app uses: the system badge (needs an app bundle, so not for package tests). Each
  /// call builds a new `AuthorizingUnreadBadge`, i.e. a fresh once-per-instance permission gate.
  public static func app() -> PostRefreshDependencies {
    #if canImport(UserNotifications)
    PostRefreshDependencies(badge: AuthorizingUnreadBadge(center: SystemBadgeNotificationCenter()))
    #else
    PostRefreshDependencies()
    #endif
  }
}

/// AUR-38 post-refresh step: retention + badge count through SyncStore, then the badge update
/// (`.off` clears a stale count) and the widget hand-off.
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
      await badge.apply(try await maintenance.run(at: now()).badge)
    } catch {
      Self.log("Post-refresh maintenance failed", error)
    }
    await widgets.refreshDidWrite()
  }

  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "refresh")
  #endif

  private static func log(_ message: String, _ error: any Error) {
    #if canImport(os)
    logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
    #endif
  }
}
