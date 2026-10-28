import Foundation
import ItemActions
import SyncStore

/// Which articles a list shows (AUR-52).
public enum LibraryItemScope: Hashable, Sendable {
  case allFollowing
  case folder(String)
  case feed(String)
  case starred
  case savedForLater
}

/// One article row: what `ItemList` acts on plus what the row displays.
public struct LibraryItemEntry: Identifiable, Hashable, Sendable {
  public let row: ItemRow
  public let title: String
  public let feedTitle: String
  public let date: Date

  public var id: String { row.id }
}

/// Builds list rows from already-fetched models (the screen's `@Query` results), so lists update
/// live as edits and sync land. Hidden articles never show; read state is the effective one
/// (`ReadState`, watermarks included). Newest first; ties by id so order is stable.
public enum LibraryItemRows {
  public static func entries(
    items: [Item], states: [ItemState], settings: Settings?, scope: LibraryItemScope
  ) -> [LibraryItemEntry] {
    let statesByID = Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
    return items.compactMap { item -> LibraryItemEntry? in
      let state = statesByID[item.id]
      guard state?.isHidden != true, scope.contains(item, state: state) else { return nil }
      return LibraryItemEntry(
        row: ItemRow(
          id: item.id,
          isRead: ReadState.isRead(item, state: state, settings: settings),
          isStarred: state?.isStarred ?? false,
          isSavedForLater: state?.isSavedForLater ?? false),
        title: item.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? LibraryActionsCopy.untitled,
        feedTitle: item.feed.map(feedTitle) ?? "",
        date: item.published ?? item.updatedAt ?? item.firstSeenAt)
    }
    .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
  }

  private static func feedTitle(_ feed: Feed) -> String {
    feed.customTitle?.nonEmpty ?? feed.title?.nonEmpty ?? URL(string: feed.normalizedURL)?.host() ?? feed.normalizedURL
  }
}

extension LibraryItemScope {
  fileprivate func contains(_ item: Item, state: ItemState?) -> Bool {
    switch self {
    case .allFollowing: item.feed != nil
    case .folder(let id): item.feed?.folders.contains { $0.id == id } ?? false
    case .feed(let id): item.feed?.normalizedURL == id
    case .starred: state?.isStarred ?? false
    case .savedForLater: state?.isSavedForLater ?? false
    }
  }
}

extension String {
  fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
