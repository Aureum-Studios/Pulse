import XCTest
@testable import ReaderPresentation

final class ReaderNavigationContextTests: XCTestCase {
  private let list = ["a", "b", "c", "d"]

  // MARK: - Construction

  func testOpeningItemPositionsCursorAtItsIndexInSourceOrder() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "c"))
    XCTAssertEqual(ctx.currentItemID, "c")
    XCTAssertEqual(ctx.position, 2)
    XCTAssertEqual(ctx.count, 4)
    XCTAssertEqual(ctx.source, .today)
  }

  func testOpeningItemNotInListYieldsNoContext() {
    XCTAssertNil(ReaderNavigationContext(source: .starred, orderedItemIDs: list, openedItemID: "z"))
  }

  func testEmptyListYieldsNoContext() {
    XCTAssertNil(ReaderNavigationContext(source: .readLater, orderedItemIDs: [String](), openedItemID: "a"))
  }

  func testDuplicateIDsKeepFirstOccurrenceSoNavigationNeverRevisits() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .folder("f1"), orderedItemIDs: ["a", "b", "a", "c"], openedItemID: "a"))
    XCTAssertEqual(ctx.orderedItemIDs, ["a", "b", "c"])
    XCTAssertEqual(ctx.nextItemID, "b")
    XCTAssertEqual(ctx.advanced()?.advanced()?.currentItemID, "c")
  }

  // MARK: - Next / previous follow list order

  func testNextAndPreviousFollowSourceOrder() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .feed("f"), orderedItemIDs: list, openedItemID: "b"))
    XCTAssertEqual(ctx.nextItemID, "c")
    XCTAssertEqual(ctx.previousItemID, "a")
    XCTAssertEqual(ctx.advanced()?.currentItemID, "c")
    XCTAssertEqual(ctx.retreated()?.currentItemID, "a")
  }

  func testWalkingForwardVisitsEveryItemInOrderThenStops() throws {
    var ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "a"))
    var visited = [ctx.currentItemID]
    while let next = ctx.advanced() { ctx = next; visited.append(ctx.currentItemID) }
    XCTAssertEqual(visited, list)
  }

  // MARK: - Edges

  func testFirstItemHasNoPreviousAndLastHasNoNext() throws {
    let first = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "a"))
    XCTAssertNil(first.previousItemID)
    XCTAssertNil(first.retreated())
    XCTAssertFalse(first.canGoPrevious)
    XCTAssertTrue(first.canGoNext)

    let last = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "d"))
    XCTAssertNil(last.nextItemID)
    XCTAssertNil(last.advanced())
    XCTAssertFalse(last.canGoNext)
    XCTAssertTrue(last.canGoPrevious)
  }

  func testSingleItemListHasNoNeighbours() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .starred, orderedItemIDs: ["only"], openedItemID: "only"))
    XCTAssertNil(ctx.nextItemID)
    XCTAssertNil(ctx.previousItemID)
  }

  // MARK: - Filters

  func testFilteredSourceOnlyNavigatesWithinFilteredItems() throws {
    // Full feed is a,b,c,d; the "unread" filter shows only a,c,d.
    let ctx = try XCTUnwrap(ReaderNavigationContext(
      source: .filtered(base: .feed("f"), filter: "unread"),
      orderedItemIDs: ["a", "c", "d"],
      openedItemID: "a"
    ))
    XCTAssertEqual(ctx.nextItemID, "c", "b is filtered out and must be skipped")
  }

  func testSnapshotIsStableWhenOpenedItemLaterLeavesTheFilter() throws {
    // Reading "c" under an unread filter must not shift the swipe order under the reader.
    let ctx = try XCTUnwrap(ReaderNavigationContext(
      source: .filtered(base: .today, filter: "unread"), orderedItemIDs: ["a", "c", "d"], openedItemID: "c"))
    XCTAssertEqual(ctx.previousItemID, "a")
    XCTAssertEqual(ctx.nextItemID, "d")
  }

  // MARK: - Refreshing the list

  func testRefreshKeepsCurrentItemAndAdoptsNewOrder() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "b"))
    let refreshed = ctx.refreshed(with: ["new", "a", "b", "d"])
    XCTAssertEqual(refreshed.currentItemID, "b")
    XCTAssertEqual(refreshed.previousItemID, "a")
    XCTAssertEqual(refreshed.nextItemID, "d", "c was removed from the source")
  }

  func testRefreshWhenCurrentItemDroppedKeepsItAnchoredAtItsFormerNeighbours() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "c"))
    // "c" no longer matches the source (e.g. unstarred). Reader stays on it; next is the item
    // that followed it, previous the one that preceded it.
    let refreshed = ctx.refreshed(with: ["a", "b", "d"])
    XCTAssertEqual(refreshed.currentItemID, "c")
    XCTAssertEqual(refreshed.previousItemID, "b")
    XCTAssertEqual(refreshed.nextItemID, "d")
  }

  func testMovingToAnotherItemInContext() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: list, openedItemID: "a"))
    XCTAssertEqual(ctx.moving(to: "d")?.previousItemID, "c")
    XCTAssertNil(ctx.moving(to: "zz"))
  }

  // MARK: - Source

  func testSourcesAreDistinguishable() {
    XCTAssertNotEqual(ReaderNavigationSource.feed("x"), .folder("x"))
    XCTAssertNotEqual(ReaderNavigationSource.filtered(base: .today, filter: "unread"), .today)
    XCTAssertEqual(ReaderNavigationSource.filtered(base: .starred, filter: "u").base, .starred)
    XCTAssertEqual(ReaderNavigationSource.readLater.base, .readLater)
  }
}

final class ReaderNavigationContextDetachedTests: XCTestCase {
  func testSwipingFromDetachedItemReattachesToTheList() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .starred, orderedItemIDs: ["a", "b", "c"], openedItemID: "b"))
    let refreshed = ctx.refreshed(with: ["a", "c"])
    XCTAssertNil(refreshed.position)
    let next = try XCTUnwrap(refreshed.advanced())
    XCTAssertEqual(next.currentItemID, "c")
    XCTAssertEqual(next.position, 1)
    XCTAssertEqual(next.previousItemID, "a")
  }

  func testDetachedFirstItemHasNoPreviousAndNextIsNewFirst() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .today, orderedItemIDs: ["a", "b"], openedItemID: "a"))
    let refreshed = ctx.refreshed(with: ["b"])
    XCTAssertNil(refreshed.previousItemID)
    XCTAssertEqual(refreshed.nextItemID, "b")
  }

  func testRefreshToEmptyListLeavesNoNeighbours() throws {
    let ctx = try XCTUnwrap(ReaderNavigationContext(source: .readLater, orderedItemIDs: ["a", "b"], openedItemID: "b"))
    let refreshed = ctx.refreshed(with: [])
    XCTAssertEqual(refreshed.currentItemID, "b")
    XCTAssertNil(refreshed.nextItemID)
    XCTAssertNil(refreshed.previousItemID)
  }

  func testNestedFilterBaseUnwrapsToRootSource() {
    let source = ReaderNavigationSource.filtered(base: .filtered(base: .folder("tech"), filter: "unread"), filter: "q")
    XCTAssertEqual(source.base, .folder("tech"))
  }
}
