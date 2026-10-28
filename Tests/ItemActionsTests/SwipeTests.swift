import Foundation
import Testing
@testable import ItemActions

/// Row swipes (story 88): each toggles one flag through the mutation seam.
@MainActor
struct SwipeTests {
  private func model(_ mutations: RecordingMutations, changes: Counter = Counter()) -> ItemListModel {
    ItemListModel(mutations: mutations, now: { t0 }, didChange: { changes.count += 1 })
  }

  @Test func swipingStarOnAnUnstarredRowStarsItThroughTheSeamAndReportsOneChange() async {
    let mutations = RecordingMutations()
    let changes = Counter()
    await model(mutations, changes: changes).perform(.toggleStar, on: row("a"))
    #expect(mutations.edits == [.starred(true, "a")])
    #expect(mutations.dates == [t0])
    #expect(changes.count == 1)
  }

  @Test func eachSwipeTogglesItsFlagBothWays() async {
    let mutations = RecordingMutations()
    let list = model(mutations)
    await list.perform(.toggleRead, on: row("a"))
    await list.perform(.toggleRead, on: row("a", read: true))
    await list.perform(.toggleStar, on: row("a", starred: true))
    await list.perform(.toggleSave, on: row("a"))
    await list.perform(.toggleSave, on: row("a", saved: true))
    #expect(mutations.edits == [
      .read(true, "a"), .read(false, "a"), .starred(false, "a"), .saved(true, "a"), .saved(false, "a"),
    ])
  }

  @Test func swipeTitlesAndSymbolsOfferTheOppositeOfTheRowState() {
    #expect(ItemSwipeAction.toggleRead.title(for: row("a")) == "Mark as Read")
    #expect(ItemSwipeAction.toggleRead.title(for: row("a", read: true)) == "Mark as Unread")
    #expect(ItemSwipeAction.toggleStar.title(for: row("a")) == "Star")
    #expect(ItemSwipeAction.toggleStar.title(for: row("a", starred: true)) == "Unstar")
    #expect(ItemSwipeAction.toggleSave.title(for: row("a")) == "Save for Later")
    #expect(ItemSwipeAction.toggleSave.title(for: row("a", saved: true)) == "Remove from Saved")
    #expect(ItemSwipeAction.toggleStar.systemImage(for: row("a")) == "star")
    #expect(ItemSwipeAction.toggleStar.systemImage(for: row("a", starred: true)) == "star.slash")
  }

  @Test func swipesAreReadOnTheLeadingEdgeAndStarSaveOnTheTrailingEdgeWithNoHide() {
    #expect(ItemSwipeAction.leading == [.toggleRead])
    #expect(ItemSwipeAction.trailing == [.toggleStar, .toggleSave])
  }

  @Test func aFailedSwipeShowsAMessageAndReportsNoChange() async {
    let mutations = RecordingMutations()
    mutations.failOnItemID = "a"
    let changes = Counter()
    let list = model(mutations, changes: changes)
    await list.perform(.toggleRead, on: row("a"))
    #expect(list.failureMessage == "Couldn’t update 1 article. Try again.")
    #expect(changes.count == 0)
    await list.perform(.toggleRead, on: row("b"))
    #expect(list.failureMessage == nil)
  }
}

@MainActor
final class Counter {
  var count = 0
}
