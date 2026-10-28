import FeedHealth
import Foundation
import WebLink

/// One Following tile (AUR-49): a subscription as the grid shows it. Mapped by `FollowingLibrary`
/// from `SyncStore.Feed`, so this module stays free of SwiftData and tests on Linux.
public struct FollowingFeed: Hashable, Identifiable, Sendable {
  /// `Feed.normalizedURL`.
  public let id: String
  /// ``displayTitle(customTitle:title:feedURL:)``.
  public let title: String
  /// The feed's icon (story 18); `nil` shows the monogram.
  public let iconURL: URL?
  public let siteURL: URL?
  /// Unread and not hidden (`SyncStore.ReadState.isUnread`), watermarks included (story 52).
  public let unreadCount: Int
  /// `Folder.id`s the feed is in (many-to-many).
  public let folderIDs: [String]
  /// `Feed.lastSuccessfulFetch` (story 22).
  public let lastSuccessfulUpdate: Date?
  /// Past the health threshold (story 57); `nil` when the feed is fine.
  public let problem: FollowingProblem?

  public init(
    id: String,
    title: String,
    iconURL: URL? = nil,
    siteURL: URL? = nil,
    unreadCount: Int,
    folderIDs: [String] = [],
    lastSuccessfulUpdate: Date? = nil,
    problem: FollowingProblem? = nil
  ) {
    self.id = id
    self.title = title
    self.iconURL = iconURL
    self.siteURL = siteURL
    self.unreadCount = unreadCount
    self.folderIDs = folderIDs
    self.lastSuccessfulUpdate = lastSuccessfulUpdate
    self.problem = problem
  }

  /// The local rename wins (story 17), then the feed's own title, then the address's host, then
  /// the address itself. Blank titles don't count.
  public static func displayTitle(customTitle: String?, title: String?, feedURL: String) -> String {
    for candidate in [customTitle, title] {
      if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
        return trimmed
      }
    }
    if let host = URL(string: feedURL)?.host, !host.isEmpty { return host }
    return feedURL
  }

  /// An icon or site address worth loading: http(s) only (WebLink's rule).
  public static func webURL(_ raw: String?) -> URL? {
    WebURLPolicy.webURL(from: raw)
  }

  /// One letter for a tile without an icon.
  public var monogram: String {
    title.first.map { String($0).uppercased() } ?? "#"
  }
}

/// A feed whose refreshes keep failing (AUR-40's threshold), for the tile marker and the feed
/// screen's banner. Built from the one shared `FeedHealthTracker`.
public struct FollowingProblem: Hashable, Sendable {
  public let consecutiveFailures: Int
  public let lastErrorClass: FeedFailureClass?

  public init(consecutiveFailures: Int, lastErrorClass: FeedFailureClass?) {
    self.consecutiveFailures = consecutiveFailures
    self.lastErrorClass = lastErrorClass
  }

  /// The tracker decides; below its threshold there's no problem to show.
  public init?(health: FeedHealth, tracker: FeedHealthTracker) {
    guard let banner = tracker.banner(for: health) else { return nil }
    self.init(consecutiveFailures: banner.consecutiveFailures, lastErrorClass: banner.lastErrorClass)
  }
}
