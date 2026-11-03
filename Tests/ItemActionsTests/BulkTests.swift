import Foundation
import Testing
@testable import ItemActions

/// Multi-select + bulk star / save / hide (stories 86, 87, 91), hide confirmed first.
@MainActor
struct BulkTests {
  private let rows = [row("a"), row("b", starred: true), row("c", read: true)]

  private func selecting(_ ids: Set<String>, _ mutations: RecordingMutations, changes: Counter = Counter())
    -> ItemListModel
  {
    let list = ItemListModel(mutations: mutations, now: { t0 }, didChange: { changes.count += 1 })
    list.beginSelecting()
    ids.forEach(list.toggleSelection)
    return list
  }

  @Test func bulkStarStarsOnlyTheSelectedRowsThatAreNotStarredAndReportsOneChange() async {
    let mutations = RecordingMutations()
    let changes = Counter()
    let list = selecting(["a", "b", "c"], mutations, changes: changes)
    #expect(ItemBulkAction.star.title(for: list.selectedRows(in: rows)) == "Star")
    await list.request(.star, rows: rows)
    #expect(mutations.edits == [.starred(true, "a"), .starred(true, "c")])
    #expect(Set(mutations.dates) == [t0])
    #expect(changes.count == 1)
  }

  @Test func bulkStarUnstarsWhenEverySelectedRowIsStarred() async {
    let mutations = RecordingMutations()
    let starred = [row("a", starred: true), row("b", starred: true)]
    let list = selecting(["a", "b"], mutations)
    #expect(ItemBulkAction.star.title(for: list.selectedRows(in: starred)) == "Unstar")
    await list.request(.star, rows: starred)
    #expect(mutations.edits == [.starred(false, "a"), .starred(false, "b")])
  }

  @Test func bulkSaveSavesTheSelection() async {
    let mutations = RecordingMutations()
    let list = selecting(["a", "b"], mutations)
    await list.request(.save, rows: rows)
    #expect(mutations.edits == [.saved(true, "a"), .saved(true, "b")])
  }

  @Test func aFinishedBulkActionEndsSelectionMode() async {
    let list = selecting(["a"], RecordingMutations())
    await list.request(.save, rows: rows)
    #expect(!list.isSelecting)
    #expect(list.selection.isEmpty)
  }

  @Test func hideAsksForConfirmationAndChangesNothingUntilConfirmed() async throws {
    let mutations = RecordingMutations()
    let list = selecting(["a", "b"], mutations)
    await list.request(.hide, rows: rows)
    #expect(mutations.edits.isEmpty)
    let pending = try #require(list.pendingConfirmation)
    #expect(pending.title == "Hide 2 articles?")
    #expect(pending.message == "Hidden articles leave all your lists. Your subscriptions don’t change.")
    #expect(pending.confirmTitle == "Hide 2 Articles")
    #expect(list.isSelecting)

    await list.confirmPending(rows: rows)
    #expect(mutations.edits == [.hidden(true, "a"), .hidden(true, "b")])
    #expect(list.pendingConfirmation == nil)
    #expect(!list.isSelecting)
  }

  /// SwiftUI dismisses a confirmation dialog (its binding goes false → `cancelPending`) before
  /// the destructive button's `Task` runs, so the dialog hands back the confirmation it showed.
  @Test func theConfirmButtonStillHidesAfterTheDialogDismissed() async throws {
    let mutations = RecordingMutations()
    let list = selecting(["a", "b"], mutations)
    await list.request(.hide, rows: rows)
    let pending = try #require(list.pendingConfirmation)
    list.cancelPending()  // dialog dismissal
    await list.confirm(pending, rows: rows)
    #expect(mutations.edits == [.hidden(true, "a"), .hidden(true, "b")])
    #expect(!list.isSelecting)
  }

  @Test func cancellingHideKeepsTheItemsAndTheSelection() async {
    let mutations = RecordingMutations()
    let list = selecting(["a"], mutations)
    await list.request(.hide, rows: rows)
    list.cancelPending()
    await list.confirmPending(rows: rows)
    #expect(mutations.edits.isEmpty)
    #expect(list.selection == ["a"])
    #expect(list.isSelecting)
  }

  @Test func singularHideCopy() async {
    let list = selecting(["a"], RecordingMutations())
    await list.request(.hide, rows: rows)
    #expect(list.pendingConfirmation?.title == "Hide 1 article?")
    #expect(list.pendingConfirmation?.confirmTitle == "Hide Article")
  }

  @Test func onlyStarAndSaveSkipConfirmation() {
    #expect(ItemBulkAction.allCases.filter(\.requiresConfirmation) == [.hide])
  }

  @Test func confirmedHideSkipsRowsThatVanishedWhileTheDialogWasUp() async {
    let mutations = RecordingMutations()
    let list = selecting(["a", "b"], mutations)
    await list.request(.hide, rows: rows)
    await list.confirmPending(rows: [row("b")])
    #expect(mutations.edits == [.hidden(true, "b")])
  }

  @Test func rowsFilteredOutAfterSelectionAreNotActedOn() async {
    let mutations = RecordingMutations()
    let list = selecting(["a", "c"], mutations)
    list.filter = .unread  // "c" is read, so it is no longer shown
    await list.request(.save, rows: rows)
    #expect(mutations.edits == [.saved(true, "a")])
  }

  @Test func nothingSelectedDoesNothing() async {
    let mutations = RecordingMutations()
    let list = selecting([], mutations)
    await list.request(.hide, rows: rows)
    #expect(list.pendingConfirmation == nil)
    #expect(mutations.edits.isEmpty)
  }

  @Test func aPartialFailureKeepsOnlyTheFailedRowsSelectedForRetry() async {
    let mutations = RecordingMutations()
    mutations.failOnItemID = "b"
    let changes = Counter()
    let list = selecting(["a", "b"], mutations, changes: changes)
    await list.request(.save, rows: rows)
    #expect(mutations.edits == [.saved(true, "a")])
    #expect(list.selection == ["b"])
    #expect(list.isSelecting)
    #expect(list.failureMessage == "Couldn’t update 1 article. Try again.")
    #expect(changes.count == 1)
  }

  @Test func selectAllSelectsTheVisibleRowsThenDeselects() {
    let list = selecting([], RecordingMutations())
    list.filter = .unread
    list.toggleSelectAll(in: rows)
    #expect(list.selection == ["a", "b"])
    list.toggleSelectAll(in: rows)
    #expect(list.selection.isEmpty)
  }

  @Test func aContextMenuActsOnTheRowsItWasOpenedForNotTheSelection() async {
    let mutations = RecordingMutations()
    let list = selecting(["a"], mutations)
    await list.request(.star, on: ["c"], rows: rows)
    #expect(mutations.edits == [.starred(true, "c")])
    await list.request(.hide, on: ["b", "c"], rows: rows)
    #expect(list.pendingConfirmation?.itemIDs == ["b", "c"])
    await list.confirmPending(rows: rows)
    #expect(list.selection == ["a"])
    #expect(list.isSelecting)
  }

  @Test func endingSelectionClearsIt() {
    let list = selecting(["a"], RecordingMutations())
    list.endSelecting()
    #expect(!list.isSelecting)
    #expect(list.selection.isEmpty)
  }
}
