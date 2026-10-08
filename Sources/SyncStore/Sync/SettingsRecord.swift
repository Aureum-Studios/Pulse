import Foundation

/// The singleton user-preferences record (`Settings.singletonID`).
///
/// Baseline values are the `Settings.default*` constants, so a fresh install's untouched defaults
/// never overwrite preferences another device actually chose.
public struct SettingsRecord: Codable, Sendable, Equatable {
  public let id: String
  public private(set) var refreshIntervalSeconds: LWWRegister<Int>
  public private(set) var textSize: LWWRegister<Double>
  public private(set) var showUnreadBadge: LWWRegister<Bool>
  public private(set) var todaySectioningMode: LWWRegister<TodaySectioningMode>

  public struct Values: Equatable, Sendable {
    public var refreshIntervalSeconds: Int
    public var textSize: Double
    public var showUnreadBadge: Bool
    public var todaySectioningMode: TodaySectioningMode

    public init(
      refreshIntervalSeconds: Int = Settings.defaultRefreshIntervalSeconds,
      textSize: Double = Settings.defaultTextSize,
      showUnreadBadge: Bool = Settings.defaultShowUnreadBadge,
      todaySectioningMode: TodaySectioningMode = Settings.defaultTodaySectioningMode
    ) {
      self.refreshIntervalSeconds = refreshIntervalSeconds
      self.textSize = textSize
      self.showUnreadBadge = showUnreadBadge
      self.todaySectioningMode = todaySectioningMode
    }
  }

  public static func baseline() -> SettingsRecord {
    let defaults = Values()
    return SettingsRecord(
      id: Settings.singletonID,
      refreshIntervalSeconds: .baseline(defaults.refreshIntervalSeconds),
      textSize: .baseline(defaults.textSize),
      showUnreadBadge: .baseline(defaults.showUnreadBadge),
      todaySectioningMode: .baseline(defaults.todaySectioningMode)
    )
  }

  public var values: Values {
    Values(
      refreshIntervalSeconds: refreshIntervalSeconds.value,
      textSize: textSize.value,
      showUnreadBadge: showUnreadBadge.value,
      todaySectioningMode: todaySectioningMode.value
    )
  }

  func merged(with other: SettingsRecord) -> SettingsRecord {
    var result = self
    result.refreshIntervalSeconds = refreshIntervalSeconds.merged(with: other.refreshIntervalSeconds)
    result.textSize = textSize.merged(with: other.textSize)
    result.showUnreadBadge = showUnreadBadge.merged(with: other.showUnreadBadge)
    result.todaySectioningMode = todaySectioningMode.merged(with: other.todaySectioningMode)
    return result
  }

  func writing(_ local: Values, using stamper: SyncStamper) -> SettingsRecord {
    var result = self
    result.refreshIntervalSeconds = refreshIntervalSeconds.writing(local.refreshIntervalSeconds, using: stamper)
    result.textSize = textSize.writing(local.textSize, using: stamper)
    result.showUnreadBadge = showUnreadBadge.writing(local.showUnreadBadge, using: stamper)
    result.todaySectioningMode = todaySectioningMode.writing(local.todaySectioningMode, using: stamper)
    return result
  }
}
