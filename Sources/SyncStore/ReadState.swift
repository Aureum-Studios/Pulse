import Foundation

/// The effective read state of an item: its explicit ``ItemState`` combined with the
/// mark-all-read watermarks (``Feed/markAllReadBefore`` and
/// ``Settings/globalMarkAllReadBefore``).
///
/// Rules:
/// - **Coverage date** = `min(published ?? updatedAt ?? firstSeenAt, firstSeenAt)`.
///   Clamping to the local `firstSeenAt` means every item present when a watermark T was taken
///   is covered. That includes undated items (RSS without `<pubDate>`), which fall back to
///   `firstSeenAt`, and items with a future feed date, which clamp to their arrival time.
///   An item that arrives later is covered only if its feed date is `<= T`.
/// - An item is **covered** when its coverage date is `<=` the feed watermark or the global
///   watermark. The covering watermark is the latest one that covers it.
/// - An explicit ``ItemState`` with `isRead == true` is always read.
/// - An explicit `isRead == false` overrides coverage only when `readChangedAt` is **strictly
///   after** the covering watermark (mark-unread after mark-all-read). **On a tie
///   (`readChangedAt == watermark`), the watermark wins**, so the item is read.
/// - Otherwise: covered → read, not covered → unread.
///
/// **Cross-device note.** `firstSeenAt` is device-local and is not synced as content. For items
/// whose feed date is `<= T`, coverage is the same on every device. For **undated** and
/// **future-dated** items, coverage depends on each device's own `firstSeenAt`. Such an item
/// that device B first stores after receiving watermark T from device A stays unread on B,
/// even if A had it before T.
public enum ReadState {
  /// Evaluates `item` against its feed's watermark and the global watermark from `settings`.
  ///
  /// Pass the singleton Settings row (or `nil` only when none exists, e.g. from
  /// ``SyncStoreSchema/existingSettings(in:)``). The global watermark lives there, so it cannot be
  /// dropped by forgetting an optional date argument.
  /// - Precondition: `state`, if given, belongs to `item` (`state.itemID == item.id`).
  public static func isRead(_ item: Item, state: ItemState?, settings: Settings?) -> Bool {
    precondition(state == nil || state!.itemID == item.id, "ItemState does not belong to item")
    return isRead(
      coverageDate: coverageDate(for: item),
      state: state,
      watermarks: ReadWatermarks(feed: item.feed, settings: settings)
    )
  }

  /// Unread for list and badge purposes: not effectively read, and not hidden.
  public static func isUnread(_ item: Item, state: ItemState?, settings: Settings?) -> Bool {
    if let state, state.isHidden { return false }
    return !isRead(item, state: state, settings: settings)
  }

  /// The date compared against watermarks: `min(published ?? updatedAt ?? firstSeenAt, firstSeenAt)`.
  /// Public so lists that order by it (Following's feed screen) use this rule, not a copy.
  public static func coverageDate(for item: Item) -> Date {
    min(item.published ?? item.updatedAt ?? item.firstSeenAt, item.firstSeenAt)
  }

  // MARK: - Internal policy

  /// The latest watermark that covers `coverageDate` (`coverageDate <= watermark`), or `nil` if
  /// none does. Compared at millisecond precision.
  static func coveringWatermark(coverageDate: Date, watermarks: ReadWatermarks) -> Date? {
    // Millisecond precision, like the watermarks themselves (see ``advanced(_:to:)``).
    let coverage = quantized(coverageDate)
    return [watermarks.feed, watermarks.global]
      .compactMap { $0 }
      .filter { coverage <= $0 }
      .max()
  }

  /// Pure evaluation from raw values.
  static func isRead(coverageDate: Date, state: ItemState?, watermarks: ReadWatermarks) -> Bool {
    if let state, state.isRead { return true }
    guard let watermark = coveringWatermark(coverageDate: coverageDate, watermarks: watermarks) else {
      return false
    }
    if let changedAt = state?.readChangedAt,
      SyncStamp.milliseconds(of: changedAt) > SyncStamp.milliseconds(of: watermark)
    {
      // An explicit mark-unread strictly after the watermark wins; on a tie the watermark wins.
      // Compared at millisecond precision: synced `readChangedAt` (a stamp) and synced watermarks
      // carry whole milliseconds, so every device must decide on the same granularity.
      return false
    }
    return true
  }

  /// Forward-only merge shared by both watermarks: `max(existing, date)`, or `date` if none.
  /// `date` is floored to whole milliseconds so the local value equals the synced one.
  static func advanced(_ existing: Date?, to date: Date) -> Date {
    let date = quantized(date)
    guard let existing else { return date }
    return max(existing, date)
  }

  /// A watermark floored to whole milliseconds (the precision sync stamps use).
  static func quantized(_ date: Date) -> Date {
    Date(timeIntervalSince1970: Double(SyncStamp.milliseconds(of: date)) / 1000)
  }
}

/// The two watermarks that apply to one item, built from its ``Feed`` and the ``Settings`` row.
struct ReadWatermarks: Equatable, Sendable {
  var feed: Date?
  var global: Date?

  init(feed: Date?, global: Date?) {
    self.feed = feed
    self.global = global
  }

  init(feed: Feed?, settings: Settings?) {
    self.init(feed: feed?.markAllReadBefore, global: settings?.globalMarkAllReadBefore)
  }
}
