#if canImport(SwiftUI)
import ItemActions
import SwiftData
import SwiftUI
import SyncStore

/// An article list over the live store (AUR-52): swipes, multi-select bulk actions and the unread
/// filter from `ItemList`, rows from `LibraryItemRows`. `@Query` keeps it current as edits, refresh
/// and sync land. `makeModel` builds the list's `ItemListModel` once per screen.
public struct LibraryItemListScreen: View {
  private let scope: LibraryItemScope
  @State private var model: ItemListModel
  @Query private var items: [Item]
  @Query private var states: [ItemState]
  @Query private var settings: [SyncStore.Settings]

  public init(scope: LibraryItemScope, makeModel: @escaping @MainActor () -> ItemListModel) {
    self.scope = scope
    _model = State(wrappedValue: makeModel())
  }

  public var body: some View {
    let entries = LibraryItemRows.entries(items: items, states: states, settings: settings.first, scope: scope)
    let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    ItemList(rows: entries.map(\.row), model: model) { row in
      if let entry = byID[row.id] { LibraryItemRowView(entry: entry) }
    }
  }
}

/// Title, feed and date, with unread and star markers.
struct LibraryItemRowView: View {
  let entry: LibraryItemEntry

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Circle()
        .fill(entry.row.isRead ? Color.clear : Color.accentColor)
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(entry.title)
          .font(.body.weight(entry.row.isRead ? .regular : .semibold))
          .lineLimit(2)
        HStack(spacing: 4) {
          Text(entry.feedTitle)
          Text(entry.date, format: .relative(presentation: .named))
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      }
      Spacer(minLength: 0)
      if entry.row.isStarred {
        Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityHidden(true)
      }
      if entry.row.isSavedForLater {
        Image(systemName: "bookmark.fill").foregroundStyle(.secondary).accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(Self.accessibilityValue(entry.row))
  }

  /// "unread, starred" etc., so VoiceOver and UI tests read the row's state.
  static func accessibilityValue(_ row: ItemRow) -> String {
    var parts = [row.isRead ? ItemActionsCopy.readState : ItemActionsCopy.unreadState]
    if row.isStarred { parts.append(ItemActionsCopy.starredState) }
    if row.isSavedForLater { parts.append(ItemActionsCopy.savedState) }
    return parts.joined(separator: ", ")
  }
}
#endif
