import Foundation

/// One item in a feed's list (AUR-49), mapped by the app from `SyncStore.Item`.
public struct FollowingItem: Hashable, Identifiable, Sendable {
  public let id: String
  public let title: String
  /// The date the list sorts by and shows: SyncStore's coverage date (the feed's date, never
  /// later than when this device first saw the item), so order matches what mark-all-read covers.
  public let date: Date
  public let isUnread: Bool
  public let link: URL?

  public init(id: String, title: String, date: Date, isUnread: Bool, link: URL? = nil) {
    self.id = id
    self.title = title
    self.date = date
    self.isUnread = isUnread
    self.link = link
  }

  /// The item's title, trimmed, or "Untitled".
  public static func displayTitle(_ title: String?) -> String {
    let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? FollowingCopy.untitled : trimmed
  }
}

/// The feed screen's All / Unread switch (story 52).
public enum FeedDetailFilter: String, CaseIterable, Hashable, Sendable {
  case all
  case unread
}

public enum FeedDetail {
  /// Newest first (story 51); equal dates by id so the order is stable. `.unread` keeps unread only.
  public static func rows(_ items: [FollowingItem], filter: FeedDetailFilter) -> [FollowingItem] {
    items
      .filter { filter == .all || $0.isUnread }
      .sorted { a, b in a.date != b.date ? a.date > b.date : a.id < b.id }
  }

  /// Mark All Read has something to do.
  public static func canMarkAllRead(_ items: [FollowingItem]) -> Bool {
    items.contains(where: \.isUnread)
  }
}
