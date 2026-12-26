import AppShell
import ReaderPresentation
import SwiftData
import SwiftUI
import SyncStore
import SyncStoreReader

/// Saved (AUR-50, stories 58–62): Starred and Read Later in one area with a switch at the top.
/// The two are independent flags, so an item can be in both lists. Tapping a row opens the
/// reader with this list as its swipe order.
struct SavedListScreen: View {
  let list: SavedList
  @Bindable var navigation: ShellNavigation
  @Environment(\.modelContext) private var modelContext
  /// Observed so the rows re-read when a star / save / read changes anywhere (also from sync).
  @Query(filter: #Predicate<ItemState> { $0.isStarred || $0.isSavedForLater }) private var states: [ItemState]
  /// Bumped on every store save, so the rows re-read when a synced item arrives after its state
  /// (which leaves `states` unchanged) without loading every `Item` into the view (B2-r2).
  @State private var saveCount = 0

  var body: some View {
    let (rows, loadFailed) = currentRows
    List {
      Section {
        Picker(selection: $navigation.savedSwitch) {
          ForEach(ShellNavigation.savedSwitchOptions, id: \.self) { option in
            Text(option.title(folders: [])).tag(option)
          }
        } label: {
          Text("Saved list")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("saved.switch")
        .listRowBackground(Color.clear)
      }
      Section {
        ForEach(rows) { row in
          Button {
            open(row.id, in: rows)
          } label: {
            SavedRowView(row: row)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("saved.row.\(row.id)")
        }
      }
    }
    .accessibilityIdentifier(destination.accessibilityID)
    .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
      saveCount &+= 1
    }
    .overlay {
      if loadFailed {
        ContentUnavailableView("Couldn't load Saved", systemImage: "exclamationmark.triangle")
          .accessibilityIdentifier("saved.loadFailed")
          .allowsHitTesting(false)
      } else if rows.isEmpty {
        ContentUnavailableView(emptyTitle, systemImage: list == .starred ? "star" : "bookmark")
          .accessibilityIdentifier("saved.empty")
          .allowsHitTesting(false)
      }
    }

  }

  private var destination: ShellDestination { list == .starred ? .starred : .readLater }
  private var source: ReaderPagingSource { list == .starred ? .starred : .readLater }

  /// The rows, and whether reading them failed (shown as such, not as an empty list). Reading
  /// the observed states and the save count here re-runs it when either changes.
  private var currentRows: (rows: [SavedRow], loadFailed: Bool) {
    _ = states
    _ = saveCount
    do {
      return (try SavedQueries.rows(list, in: modelContext), false)
    } catch {
      return ([], true)
    }
  }

  private var emptyTitle: LocalizedStringKey {
    list == .starred ? "No starred articles" : "Nothing saved for later"
  }

  private func open(_ id: String, in rows: [SavedRow]) {
    guard let context = ReaderPagingContext(source: source, orderedItemIDs: rows.map(\.id), openedItemID: id) else {
      return
    }
    navigation.openReader(context)
  }
}

private struct SavedRowView: View {
  let row: SavedRow

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(row.title)
        .font(.headline)
        .fontWeight(row.isRead ? .regular : .semibold)
        .foregroundStyle(row.isRead ? .secondary : .primary)
      if let source = row.sourceName {
        Text(source).font(.subheadline).foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }
}
