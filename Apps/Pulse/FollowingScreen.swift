import AppShell
import Following
import FollowingLibrary
import SwiftData
import SwiftUI
import SyncStore

/// All Following or one folder (AUR-49): the store's feeds as a grid of tiles with unread counts.
/// `@Query`s keep it live: refreshes, sync and this screen's own edits redraw it.
struct FollowingScreen: View {
  let scope: FollowingScope
  let folders: [ShellFolder]
  let refresh: RefreshEnvironment
  let following: FollowingActions
  /// Unsorted: `FollowingGrid` owns the order.
  @Query private var feeds: [Feed]
  @Query private var states: [ItemState]
  @Query private var settings: [SyncStore.Settings]
  /// Device-local, like the window's place; one choice for every Following grid.
  @AppStorage(FollowingScreen.sortKey) private var sort: FollowingSort = .name

  static let sortKey = "following.sort"

  var body: some View {
    let tiles = FollowingSnapshot.feeds(
      feeds, states: states, settings: settings.first, problem: refresh.health.problem(for:))
    FollowingGridView(
      sections: FollowingGrid.sections(feeds: tiles, folders: folders, scope: scope, sort: sort),
      sort: $sort,
      showsSort: scope == .all,
      unsubscribe: { try following.unsubscribe(feedIDs: Set($0)) })
      .accessibilityIdentifier(ShellDestination(scope).accessibilityID)
      .refreshable {
        await refresh.coordinator.refresh(.pullToRefresh)
      }
  }
}

extension ShellDestination {
  init(_ scope: FollowingScope) {
    switch scope {
    case .all: self = .following
    case .folder(let id): self = .folder(id: id)
    }
  }
}
