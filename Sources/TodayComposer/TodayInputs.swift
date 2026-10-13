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
  /// Local arrival time; fallback date for undated items and clamp for future-dated ones.
  public var firstSeenAt: Date
  public var imageURL: String?
  public var isUnread: Bool

  public init(
    id: String, feedID: String, title: String? = nil, summary: String? = nil,
    published: Date? = nil, firstSeenAt: Date, imageURL: String? = nil, isUnread: Bool = true
  ) {
    self.id = id
    self.feedID = feedID
    self.title = title
    self.summary = summary
    self.published = published
    self.firstSeenAt = firstSeenAt
    self.imageURL = imageURL
    self.isUnread = isUnread
  }
}

/// How Today groups cards. Mirrors SyncStore's `TodaySectioningMode` raw values.
public enum TodaySectioning: String, Codable, Sendable, CaseIterable {
  case time
  case folder
  case both
}

/// Composer inputs derived from user Settings.
public struct TodaySettings: Equatable, Sendable {
  public var sectioning: TodaySectioning
  /// How far back Today looks, in seconds.
  public var window: TimeInterval
  /// Cap on cards per section; the rest is reported as ``TodaySection/hiddenCount``. `nil` = no cap.
  public var maxCardsPerSection: Int?
  /// Include already-read items (default: unread only).
  public var includeRead: Bool

  public init(
    sectioning: TodaySectioning = .time,
    window: TimeInterval = TodaySettings.defaultWindow,
    maxCardsPerSection: Int? = nil,
    includeRead: Bool = false
  ) {
    self.sectioning = sectioning
    self.window = window
    self.maxCardsPerSection = maxCardsPerSection
    self.includeRead = includeRead
  }

  public static let defaultWindow: TimeInterval = 72 * 3600
}
