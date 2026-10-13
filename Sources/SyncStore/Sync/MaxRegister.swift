import Foundation

/// A mark-all-read watermark (``Feed/markAllReadBefore``, ``Settings/globalMarkAllReadBefore``) as a
/// map of **per-device entries**: each device writes only its own entry (an ``LWWRegister`` stamped
/// by that device), and the watermark a device applies is the max of the entries it finds plausible.
///
/// **Merge rule:** union of entries, per-entry last-writer-wins by stamp. That is a plain CRDT
/// (commutative, associative, idempotent) with no reader-dependent policy, so every device and the
/// cloud converge to the same entries whatever the sync order.
///
/// **Reading:** ``effectiveValue(ceiling:)`` = max of entries `<= ceiling`, where the ceiling is the
/// reader's now + ``futureWatermarkTolerance``. An entry from a device with a fast clock is ignored
/// by healthy devices, but can't hide anyone else's entry (it is a separate entry). Once real time
/// reaches an uncorrected fast entry it starts counting like any other.
///
/// Entries are never pruned: one per device that ever marked all read (small, but unbounded).
public struct MaxRegister: Codable, Sendable, Equatable {
  public private(set) var entries: [String: LWWRegister<Date?>]

  /// How far past the reading device's now an entry may sit and still count. Beyond it, it can
  /// only come from a fast clock and would otherwise cover every new item and beat every explicit
  /// mark-unread on every device.
  ///
  /// 5 minutes is Osniel's decision (proposed in AUR-68 review r1, B2).
  public static let futureWatermarkTolerance: TimeInterval = 5 * 60

  /// The highest entry a device whose clock reads `now` treats as plausible.
  public static func ceiling(now: Date) -> Date {
    now.addingTimeInterval(futureWatermarkTolerance)
  }

  public static let empty = MaxRegister(entries: [:])

  public init(entries: [String: LWWRegister<Date?>]) {
    self.entries = entries
  }

  private enum CodingKeys: String, CodingKey {
    case entries
  }

  /// Tolerant decode: pre-release branch builds wrote `{}` or `{"value": …}` for this field; those
  /// (and any unknown keys) decode as no entries rather than failing the whole record. Encoding is
  /// synthesized (`entries` only).
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    entries = try container.decodeIfPresent([String: LWWRegister<Date?>].self, forKey: .entries) ?? [:]
  }

  /// The effective watermark for a reader with `ceiling`: max of entries `<= ceiling`.
  public func effectiveValue(ceiling: Date) -> Date? {
    entries.values.compactMap(\.value).filter { $0 <= ceiling }.max()
  }

  /// Every entry counted, regardless of plausibility (diagnostics and tests).
  public var unfilteredValue: Date? { effectiveValue(ceiling: .distantFuture) }

  public func merged(with other: MaxRegister) -> MaxRegister {
    MaxRegister(entries: entries.merging(other.entries) { $0.merged(with: $1) })
  }

  /// Records this device's local watermark into **its own entry** only:
  /// - a plausible local value above what the register already yields is a new mark-all-read;
  /// - if this device's own entry is implausible (its clock was fast and has been fixed), it is
  ///   rewritten — an ordinary newer write — with the plausible local value, or `nil`.
  /// Otherwise nothing changes, so values applied from other devices are never copied.
  func writing(_ local: Date?, using stamper: SyncStamper, ceiling: Date) -> MaxRegister {
    let owner = stamper.deviceID
    let own = entries[owner] ?? .baseline(nil)
    let plausibleLocal = local.map(ReadState.quantized).flatMap { $0 > ceiling ? nil : $0 }
    let newValue: Date?
    if let plausibleLocal, plausibleLocal > (effectiveValue(ceiling: ceiling) ?? .distantPast) {
      newValue = plausibleLocal
    } else if let ownValue = own.value, ownValue > ceiling {
      newValue = plausibleLocal
    } else {
      return self
    }
    var result = self
    result.entries[owner] = own.writing(newValue, using: stamper)
    return result
  }
}
