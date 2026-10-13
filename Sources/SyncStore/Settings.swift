import Foundation
import SwiftData

/// User preferences — exactly one row, keyed by ``singletonID``.
@Model
public final class Settings {
  /// Stable singleton key. Always ``Settings.singletonID`` for the app row.
  @Attribute(.unique) public var id: String

  public var refreshIntervalSeconds: Int
  public var textSize: Double
  public var showUnreadBadge: Bool
  public var todaySectioningRaw: String
  /// Global mark-all-read watermark across every feed ("read before T"). It works like
  /// ``Feed/markAllReadBefore`` but applies to all feeds. Rules are in ``ReadState``.
  ///
  /// **Grow-only.** After init, the only writer is ``advanceGlobalMarkAllRead(to:)``, which takes
  /// `max(existing, new)`. Sync (AUR-22/27) **must** merge a remote value by calling
  /// ``advanceGlobalMarkAllRead(to:)`` (a max-register), **not** with per-field LWW.
  public private(set) var globalMarkAllReadBefore: Date?

  public var todaySectioningMode: TodaySectioningMode {
    get { TodaySectioningMode(rawValue: todaySectioningRaw) ?? .time }
    set { todaySectioningRaw = newValue.rawValue }
  }

  /// - Parameter globalMarkAllReadBefore: Initial watermark, used only for hydration and tests.
  ///   After init, change it only through ``advanceGlobalMarkAllRead(to:)``.
  public init(
    id: String = Settings.singletonID,
    refreshIntervalSeconds: Int = Settings.defaultRefreshIntervalSeconds,
    textSize: Double = Settings.defaultTextSize,
    showUnreadBadge: Bool = Settings.defaultShowUnreadBadge,
    todaySectioningMode: TodaySectioningMode = Settings.defaultTodaySectioningMode,
    globalMarkAllReadBefore: Date? = nil
  ) {
    self.id = id
    self.refreshIntervalSeconds = refreshIntervalSeconds
    self.textSize = textSize
    self.showUnreadBadge = showUnreadBadge
    self.todaySectioningRaw = todaySectioningMode.rawValue
    self.globalMarkAllReadBefore = globalMarkAllReadBefore
  }

  /// Mark every item in every feed read, or merge a synced global watermark. The stored watermark
  /// becomes `max(existing, date)`, or `date` if none is stored yet. Returns the stored watermark.
  ///
  /// - Parameter date: The **action time** (`.now` for a user action, or the remote value when
  ///   merging). It is not an item-date cutoff. See ``Feed/advanceMarkAllRead(to:)``.
  @discardableResult
  public func advanceGlobalMarkAllRead(to date: Date) -> Date {
    let next = ReadState.advanced(globalMarkAllReadBefore, to: date)
    globalMarkAllReadBefore = next
    return next
  }

  /// The one exception to forward-only; see ``Feed/resetImplausibleMarkAllRead(ceiling:to:)``.
  @discardableResult
  func resetImplausibleGlobalMarkAllRead(ceiling: Date, to fallback: Date?) -> Bool {
    guard let current = globalMarkAllReadBefore, current > ceiling else { return false }
    globalMarkAllReadBefore = fallback.map(ReadState.quantized)
    return true
  }

  public static let singletonID = "default"
  public static let defaultRefreshIntervalSeconds = 3600
  public static let defaultTextSize = 1.0
  public static let defaultShowUnreadBadge = true
  public static let defaultTodaySectioningMode: TodaySectioningMode = .time
}
