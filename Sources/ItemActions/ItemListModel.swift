import Foundation
import Observation

/// What one list screen needs for actions (AUR-52): the unread filter, multi-select with bulk
/// star / save / hide (hide confirmed first), and row swipes. Every edit goes through
/// ``ItemStateMutating``; `didChange` runs once per action that changed something (sync, badge).
///
/// The model never owns rows: the screen passes the current rows (from its query) to each call, so
/// a row edited elsewhere is never acted on with a stale value.
@MainActor
@Observable
public final class ItemListModel {
  public var filter: ItemListFilter = .all
  public private(set) var isSelecting = false
  public var selection: Set<String> = []
  /// A destructive bulk action waiting for confirmation; the screen shows a dialog while set.
  public private(set) var pendingConfirmation: ItemBulkConfirmation?
  /// Shown after an action failed for some items; cleared by the next action or ``dismissFailure()``.
  public private(set) var failureMessage: String?
  public private(set) var isWorking = false

  @ObservationIgnored private let mutations: any ItemStateMutating
  @ObservationIgnored private let now: @MainActor () -> Date
  @ObservationIgnored private let didChange: @MainActor () -> Void

  public init(
    mutations: any ItemStateMutating,
    now: @escaping @MainActor () -> Date = { Date() },
    didChange: @escaping @MainActor () -> Void = {}
  ) {
    self.mutations = mutations
    self.now = now
    self.didChange = didChange
  }

  // MARK: - Filter

  /// The rows the list shows under the current filter.
  public func visibleRows(_ rows: [ItemRow]) -> [ItemRow] {
    filter.apply(to: rows)
  }

  // MARK: - Swipes

  public func perform(_ swipe: ItemSwipeAction, on row: ItemRow) async {
    await run(swipe.edit(for: row), on: [row])
  }

  // MARK: - Selection

  public func beginSelecting() {
    isSelecting = true
  }

  public func endSelecting() {
    isSelecting = false
    selection = []
  }

  public func toggleSelection(_ id: String) {
    if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
  }

  /// "Select All" over the visible rows, or "Deselect All" when they are all already selected.
  public func toggleSelectAll(in rows: [ItemRow]) {
    let visible = Set(visibleRows(rows).map(\.id))
    selection = visible.isSubset(of: selection) && !visible.isEmpty ? [] : visible
  }

  /// Selected rows that are still shown. Rows filtered out or gone (hidden, deleted by sync) since
  /// they were selected are never acted on.
  public func selectedRows(in rows: [ItemRow]) -> [ItemRow] {
    visibleRows(rows).filter { selection.contains($0.id) }
  }

  // MARK: - Bulk

  /// Runs `action` on the selected rows, or asks for confirmation first when it is destructive.
  public func request(_ action: ItemBulkAction, rows: [ItemRow]) async {
    await request(action, on: selection, rows: rows)
  }

  /// Runs `action` on the shown rows in `ids` (e.g. the rows a context menu was opened for), asking
  /// for confirmation first when it is destructive.
  public func request(_ action: ItemBulkAction, on ids: Set<String>, rows: [ItemRow]) async {
    let selected = visibleRows(rows).filter { ids.contains($0.id) }
    guard !selected.isEmpty else { return }
    let isSelection = ids == selection
    if action.requiresConfirmation {
      pendingConfirmation = ItemBulkConfirmation(
        action: action, itemIDs: selected.map(\.id), isSelection: isSelection)
      return
    }
    await runBulk(action, on: selected, isSelection: isSelection)
  }

  /// Confirms the pending action, applied to those of its rows that still exist.
  public func confirmPending(rows: [ItemRow]) async {
    guard let pending = pendingConfirmation else { return }
    await confirm(pending, rows: rows)
  }

  /// Runs the confirmation a dialog showed. The dialog passes it back because SwiftUI dismisses
  /// it (`cancelPending`) before the destructive button's work runs.
  public func confirm(_ pending: ItemBulkConfirmation, rows: [ItemRow]) async {
    pendingConfirmation = nil
    let ids = Set(pending.itemIDs)
    await runBulk(pending.action, on: rows.filter { ids.contains($0.id) }, isSelection: pending.isSelection)
  }

  public func cancelPending() {
    pendingConfirmation = nil
  }

  public func dismissFailure() {
    failureMessage = nil
  }

  private func runBulk(_ action: ItemBulkAction, on selected: [ItemRow], isSelection: Bool) async {
    let failed = await run(action.edit(for: selected), on: selected)
    guard isSelection else { return }  // a context menu on other rows leaves the selection alone
    // Done with this selection; keep only what failed so the user can retry it.
    selection = failed
    if failed.isEmpty { isSelecting = false }
  }

  // MARK: - Edits

  /// Applies `edit` to every row that doesn't already have it, at one action time. Returns the ids
  /// that failed.
  @discardableResult
  private func run(_ edit: ItemEdit, on rows: [ItemRow]) async -> Set<String> {
    failureMessage = nil
    isWorking = true
    defer { isWorking = false }
    let date = now()
    var failed: Set<String> = []
    var changed = false
    for row in rows where !edit.isSatisfied(by: row) {
      do {
        try await apply(edit, itemID: row.id, at: date)
        changed = true
      } catch {
        failed.insert(row.id)
      }
    }
    if changed { didChange() }
    if !failed.isEmpty { failureMessage = ItemActionsCopy.failure(count: failed.count) }
    return failed
  }

  private func apply(_ edit: ItemEdit, itemID: String, at date: Date) async throws {
    switch edit {
    case .read(let value): try await mutations.setRead(value, itemID: itemID, at: date)
    case .starred(let value): try await mutations.setStarred(value, itemID: itemID, at: date)
    case .savedForLater(let value): try await mutations.setSavedForLater(value, itemID: itemID, at: date)
    case .hidden(let value): try await mutations.setHidden(value, itemID: itemID, at: date)
    }
  }
}
