import Foundation
import Testing
import TodayComposer
@testable import ReaderPresentation

private let list = ["a", "b", "c", "d"]

private func context(
  _ ids: [String] = list, opened: String, source: ReaderPagingSource = .today
) throws -> ReaderPagingContext<String> {
  try #require(ReaderPagingContext(source: source, orderedItemIDs: ids, openedItemID: opened))
}

struct ReaderPagingContextTests {
  // MARK: - Construction

  @Test
  func openingItemPositionsCursorAtItsIndexInSourceOrder() throws {
    let ctx = try context(opened: "c")
    #expect(ctx.currentItemID == "c")
    #expect(ctx.position == 2)
    #expect(ctx.count == 4)
    #expect(ctx.source == .today)
    #expect(!ctx.isDetached)
  }

  @Test
  func openingItemNotInListYieldsNoContext() {
    #expect(ReaderPagingContext(source: .starred, orderedItemIDs: list, openedItemID: "z") == nil)
  }

  @Test
  func emptyListYieldsNoContext() {
    #expect(ReaderPagingContext(source: .readLater, orderedItemIDs: [String](), openedItemID: "a") == nil)
  }

  @Test
  func duplicateIDsKeepFirstOccurrenceSoPagingNeverRevisits() throws {
    let ctx = try context(["a", "b", "a", "c"], opened: "a", source: .folder("f1"))
    #expect(ctx.orderedItemIDs == ["a", "b", "c"])
    #expect(ctx.nextItemID == "b")
    #expect(ctx.advanced()?.advanced()?.currentItemID == "c")
  }

  // MARK: - Order

  @Test
  func nextAndPreviousFollowSourceOrder() throws {
    let ctx = try context(opened: "b", source: .feed("f"))
    #expect(ctx.nextItemID == "c")
    #expect(ctx.previousItemID == "a")
    #expect(ctx.advanced()?.currentItemID == "c")
    #expect(ctx.retreated()?.currentItemID == "a")
  }

  @Test
  func walkingForwardVisitsEveryItemInOrderThenStops() throws {
    var ctx = try context(opened: "a")
    var visited = [ctx.currentItemID]
    while let next = ctx.advanced() { ctx = next; visited.append(ctx.currentItemID) }
    #expect(visited == list)
  }

  // MARK: - Edges

  @Test
  func firstItemHasNoPreviousAndLastHasNoNext() throws {
    let first = try context(opened: "a")
    #expect(first.previousItemID == nil)
    #expect(first.retreated() == nil)
    #expect(!first.canGoPrevious)
    #expect(first.canGoNext)

    let last = try context(opened: "d")
    #expect(last.nextItemID == nil)
    #expect(last.advanced() == nil)
    #expect(!last.canGoNext)
    #expect(last.canGoPrevious)
  }

  @Test
  func singleItemListHasNoNeighbours() throws {
    let ctx = try context(["only"], opened: "only", source: .starred)
    #expect(ctx.nextItemID == nil)
    #expect(ctx.previousItemID == nil)
  }

  // MARK: - Filters

  @Test
  func filteredSourceOnlyPagesWithinFilteredItems() throws {
    // Full feed is a,b,c,d; the "unread" filter shows only a,c,d.
    let ctx = try context(["a", "c", "d"], opened: "a", source: ReaderPagingSource(.feed(id: "f"), filter: "unread"))
    #expect(ctx.nextItemID == "c", "b is filtered out and must be skipped")
  }

  @Test
  func snapshotIsStableWhenOpenedItemLaterLeavesTheFilter() throws {
    let ctx = try context(["a", "c", "d"], opened: "c", source: ReaderPagingSource(.today, filter: "unread"))
    #expect(ctx.previousItemID == "a")
    #expect(ctx.nextItemID == "d")
  }

  // MARK: - Refresh

  @Test
  func refreshKeepsCurrentItemAndAdoptsNewOrder() throws {
    let refreshed = try context(opened: "b").refreshed(with: ["new", "a", "b", "d"])
    #expect(refreshed.currentItemID == "b")
    #expect(refreshed.previousItemID == "a")
    #expect(refreshed.nextItemID == "d", "c was removed from the source")
  }

  @Test
  func refreshWhenCurrentItemDroppedKeepsItAnchoredAtItsFormerNeighbours() throws {
    let refreshed = try context(opened: "c").refreshed(with: ["a", "b", "d"])
    #expect(refreshed.currentItemID == "c")
    #expect(refreshed.isDetached)
    #expect(refreshed.previousItemID == "b")
    #expect(refreshed.nextItemID == "d")
  }

  @Test
  func swipingFromDetachedItemReattachesToTheList() throws {
    let refreshed = try context(["a", "b", "c"], opened: "b", source: .starred).refreshed(with: ["a", "c"])
    #expect(refreshed.position == nil)
    let next = try #require(refreshed.advanced())
    #expect(next.currentItemID == "c")
    #expect(next.position == 1)
    #expect(!next.isDetached)
    #expect(next.previousItemID == "a")
  }

  @Test
  func detachedFirstItemHasNoPreviousAndNextIsNewFirst() throws {
    let refreshed = try context(["a", "b"], opened: "a").refreshed(with: ["b"])
    #expect(refreshed.previousItemID == nil)
    #expect(refreshed.nextItemID == "b")
  }

  @Test
  func refreshToEmptyListLeavesNoNeighbours() throws {
    let refreshed = try context(["a", "b"], opened: "b", source: .readLater).refreshed(with: [])
    #expect(refreshed.currentItemID == "b")
    #expect(refreshed.nextItemID == nil)
    #expect(refreshed.previousItemID == nil)
  }

  @Test
  func movingToAnotherItemInContext() throws {
    let ctx = try context(opened: "a")
    #expect(ctx.moving(to: "d")?.previousItemID == "c")
    #expect(ctx.moving(to: "zz") == nil)
  }

  // MARK: - Source

  @Test
  func sourcesAreFlatAndCompareByListAndFilter() {
    #expect(ReaderPagingSource.feed("x") != .folder("x"))
    #expect(ReaderPagingSource(.today, filter: "unread") != .today)
    #expect(ReaderPagingSource(.today, filter: "unread") == ReaderPagingSource(.today, filter: "unread"))
    #expect(ReaderPagingSource(.starred, filter: "unread").list == .starred)
    #expect(ReaderPagingSource.readLater.filter == nil)
  }

  // MARK: - Today (TodayLayout.allCards)

  @Test
  func todayPagesHeroThenVisibleSectionCardsSkippingCappedOnes() throws {
    let now = Date(timeIntervalSince1970: 0)
    func card(_ id: String) -> TodayCard { TodayCard(itemID: id, feedID: "f", date: now) }
    // Section "lastHour" had 3 items but the cap kept 2 ("h3" is hidden).
    let layout = TodayLayout(
      generatedAt: now,
      hero: card("hero"),
      sections: [
        TodaySection(kind: .time(.lastHour), cards: [card("h1"), card("h2")], hiddenCards: [card("h3")]),
        TodaySection(kind: .time(.yesterday), cards: [card("y1")]),
      ]
    )
    let ctx = try context(layout.allCards.map(\.itemID), opened: "hero")
    #expect(ctx.orderedItemIDs == ["hero", "h1", "h2", "y1"])
    let afterLastVisibleInSection = try #require(ctx.moving(to: "h2"))
    #expect(afterLastVisibleInSection.nextItemID == "y1", "capped card h3 must be skipped")
    #expect(ReaderPagingContext(source: .today, orderedItemIDs: layout.allCards.map(\.itemID), openedItemID: "h3") == nil)
  }
}
