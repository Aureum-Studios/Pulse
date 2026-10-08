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
  /// Global mark-all-read watermark across every feed. See ``ReadState``.
  public var globalMarkAllReadBefore: Date?

  public var todaySectioningMode: TodaySectioningMode {
    get { TodaySectioningMode(rawValue: todaySectioningRaw) ?? .time }
    set { todaySectioningRaw = newValue.rawValue }
  }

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

  public static let singletonID = "default"
  public static let defaultRefreshIntervalSeconds = 3600
  public static let defaultTextSize = 1.0
  public static let defaultShowUnreadBadge = true
  public static let defaultTodaySectioningMode: TodaySectioningMode = .time
}
