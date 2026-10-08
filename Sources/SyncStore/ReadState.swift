import Foundation

/// Effective read evaluation: explicit ``ItemState`` combined with mark-all-read watermarks.
///
/// Rules:
/// - The watermark comparison date for an item is `published ?? updated`. Items with neither
///   are never covered by a watermark alone.
/// - An item is covered when its date is `<=` the feed watermark (``Feed/markAllReadBefore``)
///   or the global watermark (``Settings/globalMarkAllReadBefore``).
/// - An explicit ``ItemState`` with `isRead == true` is always read.
/// - An explicit `isRead == false` overrides coverage only when `readChangedAt` is strictly
///   after the latest covering watermark (mark-unread after mark-all-read).
/// - Otherwise covered → read, not covered → unread.
public enum ReadState {
  /// Date compared against watermarks: `published ?? updated`.
  public static func watermarkDate(for item: Item) -> Date? {
    item.published ?? item.updated
  }

  /// The latest watermark that covers `itemDate`, or `nil` if none applies.
  public static func coveringWatermark(
    itemDate: Date?,
    feedWatermark: Date?,
    globalWatermark: Date?
  ) -> Date? {
    guard let itemDate else { return nil }
    return [feedWatermark, globalWatermark]
      .compactMap { $0 }
      .filter { itemDate <= $0 }
      .max()
  }

  /// Pure evaluation from raw values — usable without a model context.
  public static func isRead(
    itemDate: Date?,
    state: ItemState?,
    feedWatermark: Date?,
    globalWatermark: Date?
  ) -> Bool {
    if let state, state.isRead { return true }
    guard let watermark = coveringWatermark(
      itemDate: itemDate,
      feedWatermark: feedWatermark,
      globalWatermark: globalWatermark
    ) else {
      return false
    }
    if let changedAt = state?.readChangedAt, changedAt > watermark {
      // Explicit mark-unread after the watermark wins.
      return false
    }
    return true
  }

  /// Evaluates `item` using its feed's watermark and the given global watermark.
  public static func isRead(_ item: Item, state: ItemState?, globalWatermark: Date?) -> Bool {
    isRead(
      itemDate: watermarkDate(for: item),
      state: state,
      feedWatermark: item.feed?.markAllReadBefore,
      globalWatermark: globalWatermark
    )
  }

  /// Unread for list/badge purposes: not effectively read and not hidden.
  public static func isUnread(_ item: Item, state: ItemState?, globalWatermark: Date?) -> Bool {
    if let state, state.isHidden { return false }
    return !isRead(item, state: state, globalWatermark: globalWatermark)
  }
}
