import Foundation
import SwiftData

/// User preferences — typically a single row in the store.
@Model
public final class Settings {
  public var refreshIntervalSeconds: Int
  public var textSize: Double
  public var showUnreadBadge: Bool
  public var todaySectioningRaw: String

  public var todaySectioningMode: TodaySectioningMode {
    get { TodaySectioningMode(rawValue: todaySectioningRaw) ?? .time }
    set { todaySectioningRaw = newValue.rawValue }
  }

  public init(
    refreshIntervalSeconds: Int = Settings.defaultRefreshIntervalSeconds,
    textSize: Double = Settings.defaultTextSize,
    showUnreadBadge: Bool = Settings.defaultShowUnreadBadge,
    todaySectioningMode: TodaySectioningMode = Settings.defaultTodaySectioningMode
  ) {
    self.refreshIntervalSeconds = refreshIntervalSeconds
    self.textSize = textSize
    self.showUnreadBadge = showUnreadBadge
    self.todaySectioningRaw = todaySectioningMode.rawValue
  }

  public static let defaultRefreshIntervalSeconds = 3600
  public static let defaultTextSize = 1.0
  public static let defaultShowUnreadBadge = true
  public static let defaultTodaySectioningMode: TodaySectioningMode = .time
}
