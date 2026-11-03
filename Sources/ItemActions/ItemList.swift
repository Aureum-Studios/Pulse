#if canImport(SwiftUI)
import SwiftUI

/// A list of items with the AUR-52 actions: row swipes (read leading; star, save trailing), the
/// unread filter (toolbar menu), multi-select with a bulk bar (star / save / hide, hide confirmed),
/// and a per-row context menu (right-click on Mac, long-press on iOS). Lists (AUR-49/50) pass their
/// rows and a row view; the model performs every edit through ``ItemStateMutating``.
///
/// Selecting: iOS uses Select / Done (edit mode); Mac uses the list's native ⌘/⇧-click selection,
/// and the bulk bar appears whenever rows are selected.
public struct ItemList<RowContent: View>: View {
  private let rows: [ItemRow]
  @Bindable private var model: ItemListModel
  private let rowContent: (ItemRow) -> RowContent

  public init(rows: [ItemRow], model: ItemListModel, @ViewBuilder row: @escaping (ItemRow) -> RowContent) {
    self.rows = rows
    self.model = model
    self.rowContent = row
  }

  private var visible: [ItemRow] { model.visibleRows(rows) }
  private var selected: [ItemRow] { model.selectedRows(in: rows) }

  private var showsBulkBar: Bool {
    #if os(iOS)
    model.isSelecting
    #else
    !selected.isEmpty
    #endif
  }

  public var body: some View {
    List(selection: selectionBinding) {
      ForEach(visible) { row in
        rowContent(row)
          .tag(row.id)
          .accessibilityIdentifier("itemList.row.\(row.id)")
          .swipeActions(edge: .leading, allowsFullSwipe: true) {
            ForEach(ItemSwipeAction.leading, id: \.self) { swipeButton($0, row: row) }
          }
          .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            ForEach(ItemSwipeAction.trailing, id: \.self) { swipeButton($0, row: row) }
          }
      }
    }
    .contextMenu(forSelectionType: String.self) { ids in
      contextMenu(for: ids)
    }
    .overlay {
      if visible.isEmpty {
        Text(model.filter == .unread ? ItemActionsCopy.emptyUnread : ItemActionsCopy.emptyAll)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("itemList.empty")
      }
    }
    #if os(iOS)
    .environment(\.editMode, .constant(model.isSelecting ? .active : .inactive))
    #endif
    .toolbar { toolbarContent }
    .safeAreaInset(edge: .bottom) {
      if showsBulkBar { bulkBar }
    }
    .confirmationDialog(
      model.pendingConfirmation?.title ?? "",
      isPresented: confirmationBinding,
      titleVisibility: .visible,
      presenting: model.pendingConfirmation
    ) { pending in
      Button(pending.confirmTitle, role: .destructive) {
        Task { await model.confirm(pending, rows: rows) }
      }
      .accessibilityIdentifier("itemList.confirm.hide")
      Button(ItemActionsCopy.cancel, role: .cancel) { model.cancelPending() }
        .accessibilityIdentifier("itemList.confirm.cancel")
    } message: { pending in
      Text(pending.message)
    }
    .alert(
      model.failureMessage ?? "",
      isPresented: failureBinding
    ) {
      Button("OK") { model.dismissFailure() }
    }
    .onChange(of: model.filter) { _, _ in
      // Keep the selection to what is shown, so a bulk action never touches hidden-by-filter rows.
      model.selection.formIntersection(model.visibleRows(rows).map(\.id))
    }
  }

  // MARK: - Pieces

  private var selectionBinding: Binding<Set<String>> {
    #if os(iOS)
    // Outside Select mode, taps belong to the rows (AUR-50 opens the reader), not to selection.
    model.isSelecting ? $model.selection : .constant([])
    #else
    $model.selection
    #endif
  }

  private var confirmationBinding: Binding<Bool> {
    Binding(get: { model.pendingConfirmation != nil }, set: { if !$0 { model.cancelPending() } })
  }

  private var failureBinding: Binding<Bool> {
    Binding(get: { model.failureMessage != nil }, set: { if !$0 { model.dismissFailure() } })
  }

  private func swipeButton(_ action: ItemSwipeAction, row: ItemRow) -> some View {
    Button {
      Task { await model.perform(action, on: row) }
    } label: {
      Label(action.title(for: row), systemImage: action.systemImage(for: row))
    }
    .tint(tint(for: action))
    .accessibilityIdentifier(action.accessibilityID)
  }

  private func tint(for action: ItemSwipeAction) -> Color {
    switch action {
    case .toggleRead: .blue
    case .toggleStar: .yellow
    case .toggleSave: .orange
    }
  }

  @ViewBuilder
  private func contextMenu(for ids: Set<String>) -> some View {
    let menuRows = visible.filter { ids.contains($0.id) }
    if menuRows.count == 1, let row = menuRows.first {
      ForEach(ItemSwipeAction.allCases, id: \.self) { action in
        Button {
          Task { await model.perform(action, on: row) }
        } label: {
          Label(action.title(for: row), systemImage: action.systemImage(for: row))
        }
      }
      Divider()
    }
    if !menuRows.isEmpty {
      ForEach(ItemBulkAction.allCases, id: \.self) { action in
        if menuRows.count > 1 || action == .hide {
          Button(role: action == .hide ? .destructive : nil) {
            Task { await model.request(action, on: ids, rows: rows) }
          } label: {
            Label(action.title(for: menuRows), systemImage: action.systemImage(for: menuRows))
          }
        }
      }
    }
  }

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    ToolbarItem {
      Menu {
        Picker(ItemActionsCopy.filterLabel, selection: $model.filter) {
          ForEach(ItemListFilter.allCases, id: \.self) { filter in
            Text(filter.title).tag(filter)
          }
        }
        .pickerStyle(.inline)
      } label: {
        Label(
          ItemActionsCopy.filterLabel,
          systemImage: model.filter == .unread
            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
      }
      .accessibilityIdentifier("itemList.filter")
      .accessibilityValue(model.filter.title)
    }
    #if os(iOS)
    ToolbarItem {
      if model.isSelecting {
        Button(ItemActionsCopy.done) { model.endSelecting() }
          .accessibilityIdentifier("itemList.done")
      } else {
        Button(ItemActionsCopy.select) { model.beginSelecting() }
          .accessibilityIdentifier("itemList.select")
          .disabled(visible.isEmpty)
      }
    }
    #endif
  }

  private var bulkBar: some View {
    let selected = self.selected
    let allSelected = !visible.isEmpty && selected.count == visible.count
    return HStack(spacing: 16) {
      Button(allSelected ? ItemActionsCopy.deselectAll : ItemActionsCopy.selectAll) {
        model.toggleSelectAll(in: rows)
      }
      .accessibilityIdentifier("itemList.selectAll")
      Spacer()
      Text(ItemActionsCopy.selectedCount(selected.count))
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("itemList.selectedCount")
      Spacer()
      ForEach(ItemBulkAction.allCases, id: \.self) { action in
        Button(role: action == .hide ? .destructive : nil) {
          Task { await model.request(action, rows: rows) }
        } label: {
          Label(action.title(for: selected), systemImage: action.systemImage(for: selected))
            .labelStyle(.iconOnly)
        }
        .accessibilityLabel(action.title(for: selected))
        .accessibilityIdentifier(action.accessibilityID)
        .disabled(selected.isEmpty || model.isWorking)
      }
    }
    .padding(.horizontal)
    .padding(.vertical, 10)
    .background(.bar)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("itemList.bulkBar")
  }
}
#endif
