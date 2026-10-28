import FeedHealth
import Following
import Foundation
import SwiftData
import SyncStore

/// SwiftData → Following (AUR-49): maps loaded `Feed`s to grid tiles. Pure over models the caller
/// already fetched (the app's `@Query`s), so the grid never runs a fetch per tile. Call it on the
/// models' context actor (the main actor for the app's `@Query` results).
public enum FollowingSnapshot {
  /// One tile per feed. Unread counts use `ReadState.isUnread` (watermarks, explicit state,
  /// hidden excluded), the same rule as every other unread number.
  public static func feeds(
    _ feeds: [Feed],
    states: [ItemState],
    settings: Settings?,
    problem: (String) -> FollowingProblem? = { _ in nil }
  ) -> [FollowingFeed] {
    let statesByItemID = index(states)
    return feeds.map { feed in
      FollowingFeed(
        id: feed.normalizedURL,
        title: FollowingFeed.displayTitle(customTitle: feed.customTitle, title: feed.title, feedURL: feed.normalizedURL),
        iconURL: FollowingFeed.webURL(feed.iconURL),
        siteURL: FollowingFeed.webURL(feed.siteURL),
        unreadCount: feed.items.reduce(0) {
          $0 + (ReadState.isUnread($1, state: statesByItemID[$1.id], settings: settings) ? 1 : 0)
        },
        folderIDs: feed.folders.map(\.id),
        lastSuccessfulUpdate: feed.lastSuccessfulFetch,
        problem: problem(feed.normalizedURL))
    }
  }

  static func index(_ states: [ItemState]) -> [String: ItemState] {
    Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
  }
}
