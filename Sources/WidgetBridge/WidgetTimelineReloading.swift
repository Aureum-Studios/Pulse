import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Widget kinds Pulse ships. A widget extension's `Widget.kind` must use these exact strings.
public enum TodayWidgetKind {
  /// The Today widget (small / medium / large, AUR-56).
  public static let today = "studios.aureum.pulse.today"
}

/// Asks WidgetKit to reload timelines. Injected so package tests never touch `WidgetCenter`.
public protocol WidgetTimelineReloading: Sendable {
  func reloadTimelines(ofKind kind: String)
}

/// Reloads nothing (platforms without WidgetKit, previews).
public struct NoTimelineReloader: WidgetTimelineReloading {
  public init() {}
  public func reloadTimelines(ofKind kind: String) {}
}

#if canImport(WidgetKit)
/// `WidgetCenter.shared` (iOS 17 / macOS 14, the package minimum).
public struct WidgetCenterTimelineReloader: WidgetTimelineReloading {
  public init() {}
  public func reloadTimelines(ofKind kind: String) {
    WidgetCenter.shared.reloadTimelines(ofKind: kind)
  }
}
#endif
