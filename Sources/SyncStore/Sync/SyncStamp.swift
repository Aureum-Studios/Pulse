import Foundation

/// When, and on which device, a single synced field was written.
///
/// Stamps are totally ordered the same way on every device: first by `milliseconds`, then by
/// `deviceID` (lexicographic). That deterministic tie-break is what makes two devices that saw
/// the same pair of concurrent writes pick the same winner and converge.
public struct SyncStamp: Codable, Sendable, Hashable, Comparable {
  /// Milliseconds since 1970. Integral so a stamp survives any encoding bit-for-bit.
  public let milliseconds: Int64
  public let deviceID: String

  public init(milliseconds: Int64, deviceID: String) {
    self.milliseconds = milliseconds
    self.deviceID = deviceID
  }

  /// Stamp of a field nobody has written yet; the field holds its record's documented default.
  /// Loses to every real write, so a device's untouched defaults never clobber a real edit.
  public static let baseline = SyncStamp(milliseconds: .min, deviceID: "")

  public var isBaseline: Bool { self == .baseline }

  public var date: Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

  public static func < (lhs: SyncStamp, rhs: SyncStamp) -> Bool {
    (lhs.milliseconds, lhs.deviceID) < (rhs.milliseconds, rhs.deviceID)
  }

  static func milliseconds(of date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
  }
}

/// A last-writer-wins register: one field's value plus the stamp of the write that produced it.
///
/// **Merge rule:** the higher stamp wins. Stamps are unique per write (a device never issues the
/// same stamp twice for a field, see ``SyncStamper``), so equal stamps mean the same write and
/// either side may be returned. The merge is therefore commutative, associative and idempotent.
public struct LWWRegister<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
  public private(set) var value: Value
  public private(set) var stamp: SyncStamp

  public init(_ value: Value, stamp: SyncStamp) {
    self.value = value
    self.stamp = stamp
  }

  static func baseline(_ value: Value) -> LWWRegister {
    LWWRegister(value, stamp: .baseline)
  }

  public func merged(with other: LWWRegister) -> LWWRegister {
    other.stamp > stamp ? other : self
  }

  /// Records a local write; a write gets a fresh stamp strictly newer than the one it replaces.
  ///
  /// A changed value is always a write. An unchanged value is a write only when the model
  /// observed an explicit edit (`observedAt`) after the current stamp: e.g. an explicit
  /// mark-unread on an item that was never read (`false` over the baseline `false`), whose
  /// `readChangedAt` must reach other devices to beat a mark-all-read watermark. Otherwise
  /// unchanged values keep their stamp (re-saving is not an edit). Values applied from a merged
  /// record carry the stamp's own time, which is never after it, so applying never re-stamps.
  func writing(_ newValue: Value, observedAt: Date? = nil, using stamper: SyncStamper) -> LWWRegister {
    if newValue == value {
      guard let observedAt, SyncStamp.milliseconds(of: observedAt) > stamp.milliseconds else { return self }
    }
    return LWWRegister(newValue, stamp: stamper.stamp(replacing: stamp, observedAt: observedAt))
  }
}

/// Issues stamps for local writes on one device: a per-field hybrid logical clock.
struct SyncStamper: Sendable {
  let deviceID: String
  let now: @Sendable () -> Date

  /// Stamp for a local write replacing a value stamped `previous`.
  ///
  /// Uses `observedAt` (when the model recorded the edit, e.g. `ItemState.readChangedAt`) or,
  /// when the model doesn't track it, the injected clock. Never returns anything `<= previous`:
  /// an edit made after seeing a value always supersedes that value, even if this device's
  /// clock lags the device that wrote it.
  func stamp(replacing previous: SyncStamp, observedAt: Date?) -> SyncStamp {
    let wallClock = SyncStamp.milliseconds(of: observedAt ?? now())
    guard !previous.isBaseline else { return SyncStamp(milliseconds: wallClock, deviceID: deviceID) }
    // Saturate instead of trapping if a corrupt remote stamp sits at Int64.max.
    let (successor, overflowed) = previous.milliseconds.addingReportingOverflow(1)
    let floor = overflowed ? Int64.max : successor
    return SyncStamp(milliseconds: max(wallClock, floor), deviceID: deviceID)
  }
}
