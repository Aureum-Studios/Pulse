import Foundation
import SwiftData

/// Bulk mark-all-read as compact watermarks ("read before T") — never per-item ``ItemState`` rows.
///
/// Watermarks are monotonic: advancing takes `max(existing, at)`, so a stale or out-of-order
/// apply (e.g. from another device with clock skew) can never un-read items.
public enum MarkAllRead {
  /// Marks every item in `feed` dated at or before `date` as read. Returns the stored watermark.
  @discardableResult
  public static func markAllRead(_ feed: Feed, at date: Date = .now) -> Date {
    let next = advanced(feed.markAllReadBefore, to: date)
    feed.markAllReadBefore = next
    return next
  }

  /// Marks every item across all feeds dated at or before `date` as read. Returns the stored watermark.
  @discardableResult
  public static func markAllReadGlobally(_ settings: Settings, at date: Date = .now) -> Date {
    let next = advanced(settings.globalMarkAllReadBefore, to: date)
    settings.globalMarkAllReadBefore = next
    return next
  }

  /// Global mark-all-read via the singleton ``Settings`` row in `context`.
  @MainActor
  @discardableResult
  public static func markAllReadGlobally(in context: ModelContext, at date: Date = .now) throws -> Date {
    markAllReadGlobally(try SyncStoreSchema.settings(in: context), at: date)
  }

  static func advanced(_ existing: Date?, to date: Date) -> Date {
    guard let existing else { return date }
    return max(existing, date)
  }
}
