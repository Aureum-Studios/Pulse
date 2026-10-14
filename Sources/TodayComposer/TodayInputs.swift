import Foundation

/// Presentation-agnostic, value-type view of the library that Today composes from.
///
/// Built by the app from SyncStore (SwiftData) rows; kept independent of SyncStore so the
/// composer is pure and runs on Linux. `isUnread` is pre-evaluated (e.g. via `ReadState.isUnread`).
public struct TodayLibrarySnapshot: Equatable, Sendable {
  public var feeds: [TodayFeed]
  public var folders: [TodayFolder]
  public var items: [TodayItem]

  public init(feeds: [TodayFeed] = [], folders: [TodayFolder] = [], items: [TodayItem] = []) {
    self.feeds = feeds
    self.folders = folders
    self.items = items
  }
}

public struct TodayFeed: Equatable, Sendable {
  public var id: String
  public var title: String?
  public var folderID: String?
  public init(id: String, title: String? = nil, folderID: String? = nil) {
    self.id = id
    self.title = title
    self.folderID = folderID
  }
}

public struct TodayFolder: Equatable, Sendable {
  public var id: String
  public var name: String
  public init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}

public struct TodayItem: Equatable, Sendable {
  public var id: String
  public var feedID: String
  public var title: String?
  public var summary: String?
  public var published: Date?
  /// Feed-provided "updated" date; used when `published` is missing.
  public var updatedAt: Date?
  /// Local arrival time; fallback date for undated items and clamp for future-dated ones.
  public var firstSeenAt: Date
  public var imageURL: String?
  public var isUnread: Bool

  public init(
    id: String, feedID: String, title: String? = nil, summary: String? = nil,
    published: Date? = nil, updatedAt: Date? = nil, firstSeenAt: Date, imageURL: String? = nil, isUnread: Bool = true
  ) {
    self.id = id
    self.feedID = feedID
    self.title = title
    self.summary = summary
    self.published = published
    self.updatedAt = updatedAt
    self.firstSeenAt = firstSeenAt
    self.imageURL = imageURL
    self.isUnread = isUnread
  }

  /// Date Today sorts, buckets and windows by: `min(published ?? updatedAt ?? firstSeenAt,
  /// firstSeenAt)`. Identical to SyncStore's `ReadState.coverageDate(for:)` (pinned by
  /// `TodayComposerParityTests`), so Today and read coverage agree on an item's date.
  public var effectiveDate: Date {
    min(published ?? updatedAt ?? firstSeenAt, firstSeenAt)
  }
}

/// How Today groups cards. Same raw values as SyncStore's `TodaySectioningMode`; pinned by
/// `TodayComposerParityTests` (Apple platforms).
public enum TodaySectioning: String, Codable, Sendable, CaseIterable {
  case time
  case folder
  case both
}

/// Composer inputs derived from user Settings.
public struct TodaySettings: Equatable, Sendable {
  public var sectioning: TodaySectioning
  /// How far back Today looks, in seconds.
  /// Zero, negative or non-finite values are treated as ``defaultWindow`` (see ``effectiveWindow``);
  /// they never crash, since this may come from synced or persisted settings.
  public var window: TimeInterval
  /// Cap on cards per section; the rest is reported as ``TodaySection/hiddenCount``. `nil` = no cap.
  /// Negative values clamp to 0. A cap of 0 keeps each section with no cards, reporting all of its
  /// cards in `hiddenCount` (a "counts only" layout); the hero is unaffected.
  public var maxCardsPerSection: Int?
  /// Cap on cards from one feed within a section. Extra cards overflow, newest first, to the next
  /// later section in the same lane and never cross folders: `.time` → next later time bucket;
  /// `.both` → next later time bucket of the same folder group; `.folder` → none, so they stay in
  /// their folder's section. The last section of a lane keeps them, so this cap never hides
  /// content. `nil` = no cap. Applied before ``maxCardsPerSection``.
  public var maxCardsPerFeedPerSection: PerFeedCap?
  /// Include already-read items (default: unread only).
  public var includeRead: Bool

  public init(
    sectioning: TodaySectioning = .time,
    window: TimeInterval = TodaySettings.defaultWindow,
    maxCardsPerSection: Int? = nil,
    maxCardsPerFeedPerSection: PerFeedCap? = nil,
    includeRead: Bool = false
  ) {
    self.maxCardsPerFeedPerSection = maxCardsPerFeedPerSection
    self.sectioning = sectioning
    self.window = window
    self.maxCardsPerSection = maxCardsPerSection
    self.includeRead = includeRead
  }

  /// ``window`` if it is finite and > 0, otherwise ``defaultWindow``. The composer uses only this.
  public var effectiveWindow: TimeInterval {
    window.isFinite && window > 0 ? window : Self.defaultWindow
  }

  public static let defaultWindow: TimeInterval = 72 * 3600
}

/// A per-feed, per-section card limit; always at least 1. Invalid input is rejected (`nil`), never
/// silently repaired, so callers decide how to handle it.
public struct PerFeedCap: Equatable, Hashable, Sendable {
  public let value: Int
  public init?(_ value: Int) {
    guard value >= 1 else { return nil }
    self.value = value
  }
}
