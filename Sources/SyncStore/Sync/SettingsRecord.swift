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
  /// Global mark-all-read watermark. Per-device entries merged as a CRDT, read as the max of plausible entries (see ``MaxRegister``); never one LWW value. Absent in
  /// records written before AUR-68; those decode as `.empty`.
  public private(set) var globalMarkAllReadBefore: MaxRegister

  public struct Values: Equatable, Sendable {
    public var refreshIntervalSeconds: Int
    public var textSize: Double
    public var showUnreadBadge: Bool
    public var todaySectioningMode: TodaySectioningMode
    /// The **local** model's watermark (capture input). Record `values` leave it `nil`: read a
    /// record's watermark with `effectiveValue(ceiling:)`, never unfiltered.
    public var globalMarkAllReadBefore: Date?

    public init(
      refreshIntervalSeconds: Int = Settings.defaultRefreshIntervalSeconds,
      textSize: Double = Settings.defaultTextSize,
      showUnreadBadge: Bool = Settings.defaultShowUnreadBadge,
      todaySectioningMode: TodaySectioningMode = Settings.defaultTodaySectioningMode,
      globalMarkAllReadBefore: Date? = nil
    ) {
      self.refreshIntervalSeconds = refreshIntervalSeconds
      self.textSize = textSize
      self.showUnreadBadge = showUnreadBadge
      self.todaySectioningMode = todaySectioningMode
      self.globalMarkAllReadBefore = globalMarkAllReadBefore
    }
  }

  public static func baseline() -> SettingsRecord {
    let defaults = Values()
    return SettingsRecord(
      id: Settings.singletonID,
      refreshIntervalSeconds: .baseline(defaults.refreshIntervalSeconds),
      textSize: .baseline(defaults.textSize),
      showUnreadBadge: .baseline(defaults.showUnreadBadge),
      todaySectioningMode: .baseline(defaults.todaySectioningMode),
      globalMarkAllReadBefore: .empty
    )
  }

  init(
    id: String,
    refreshIntervalSeconds: LWWRegister<Int>,
    textSize: LWWRegister<Double>,
    showUnreadBadge: LWWRegister<Bool>,
    todaySectioningMode: LWWRegister<TodaySectioningMode>,
    globalMarkAllReadBefore: MaxRegister
  ) {
    self.id = id
    self.refreshIntervalSeconds = refreshIntervalSeconds
    self.textSize = textSize
    self.showUnreadBadge = showUnreadBadge
    self.todaySectioningMode = todaySectioningMode
    self.globalMarkAllReadBefore = globalMarkAllReadBefore
  }

  private enum CodingKeys: String, CodingKey {
    case id, refreshIntervalSeconds, textSize, showUnreadBadge, todaySectioningMode, globalMarkAllReadBefore
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.value(.id)
    refreshIntervalSeconds = try container.value(.refreshIntervalSeconds)
    textSize = try container.value(.textSize)
    showUnreadBadge = try container.value(.showUnreadBadge)
    todaySectioningMode = try container.value(.todaySectioningMode)
    // Records from before AUR-68 have no watermark.
    globalMarkAllReadBefore =
      try container.value(.globalMarkAllReadBefore, ifAbsent: MaxRegister.empty)
  }

  public var values: Values {
    Values(
      refreshIntervalSeconds: refreshIntervalSeconds.value,
      textSize: textSize.value,
      showUnreadBadge: showUnreadBadge.value,
      todaySectioningMode: todaySectioningMode.value,
      // Not the synced value: a reader needs `globalMarkAllReadBefore.effectiveValue(ceiling:)`.
      globalMarkAllReadBefore: nil
    )
  }

  func merged(with other: SettingsRecord) -> SettingsRecord {
    var result = self
    result.refreshIntervalSeconds = refreshIntervalSeconds.merged(with: other.refreshIntervalSeconds)
    result.textSize = textSize.merged(with: other.textSize)
    result.showUnreadBadge = showUnreadBadge.merged(with: other.showUnreadBadge)
    result.todaySectioningMode = todaySectioningMode.merged(with: other.todaySectioningMode)
    result.globalMarkAllReadBefore = globalMarkAllReadBefore.merged(with: other.globalMarkAllReadBefore)
    return result
  }

  func writing(_ local: Values, using stamper: SyncStamper, watermarkCeiling: Date = .distantFuture) -> SettingsRecord {
    var result = self
    result.refreshIntervalSeconds = refreshIntervalSeconds.writing(local.refreshIntervalSeconds, using: stamper)
    result.textSize = textSize.writing(local.textSize, using: stamper)
    result.showUnreadBadge = showUnreadBadge.writing(local.showUnreadBadge, using: stamper)
    result.todaySectioningMode = todaySectioningMode.writing(local.todaySectioningMode, using: stamper)
    result.globalMarkAllReadBefore = globalMarkAllReadBefore.writing(local.globalMarkAllReadBefore, using: stamper, ceiling: watermarkCeiling)
    return result
  }
}
