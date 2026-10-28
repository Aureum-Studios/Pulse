import Following
import FollowingLibrary
import SwiftData
import SwiftUI
import SyncStore

/// One feed (AUR-49 stories 51–57), pushed from its Following tile. `@Query`s keep it live; once
/// the feed is gone (unsubscribed here or by sync) `ShellNavigation.feedsDidChange` closes it.
struct FeedScreen: View {
  let feedID: String
  let refresh: RefreshEnvironment
  let following: FollowingActions
  @Query private var feeds: [Feed]
  @Query private var items: [Item]
  @Query private var states: [ItemState]
  @Query private var settings: [SyncStore.Settings]
  /// Per visit: every feed opens on All.
  @State private var filter: FeedDetailFilter = .all

  init(feedID: String, refresh: RefreshEnvironment, following: FollowingActions) {
    self.feedID = feedID
    self.refresh = refresh
    self.following = following
    _feeds = Query(filter: #Predicate<Feed> { $0.normalizedURL == feedID })
    _items = Query(filter: #Predicate<Item> { $0.feed?.normalizedURL == feedID })
  }

  var body: some View {
    let tile = FollowingSnapshot.feeds(
      feeds, states: states, settings: settings.first, problem: refresh.health.problem(for:)
    ).first
    if let tile {
      FeedDetailView(
        feed: tile,
        items: FollowingSnapshot.items(items, states: states, settings: settings.first),
        filter: $filter,
        actions: actions)
        .navigationTitle(tile.title)
    } else {
      // Special case: the feed is gone until `feedsDidChange` pops this screen.
      ContentUnavailableView(
        FollowingCopy.feedRemoved, systemImage: "minus.circle",
        description: Text(FollowingCopy.feedRemovedMessage))
    }
  }

  private var actions: FeedDetailActions {
    let feedID = feedID
    let coordinator = refresh.coordinator
    let following = following
    return FeedDetailActions(
      markAllRead: { try await following.markAllRead(feedID: feedID) },
      retry: { await coordinator.refresh(.retryNow(feedID: feedID)) },
      refresh: { await coordinator.refresh(.pullToRefresh) },
      rename: { try following.rename(feedID: feedID, to: $0) },
      unsubscribe: { try following.unsubscribe(feedIDs: [feedID]) })
  }
}
