import Testing
@testable import ItemActions

/// The unread filter (story 89).
@MainActor
struct FilterTests {
  private let rows = [row("a"), row("b", read: true), row("c", starred: true)]

  @Test func allShowsEveryRowInOrder() {
    let list = ItemListModel(mutations: RecordingMutations())
    #expect(list.filter == .all)
    #expect(list.visibleRows(rows).map(\.id) == ["a", "b", "c"])
  }

  @Test func unreadShowsOnlyUnreadRowsInOrder() {
    let list = ItemListModel(mutations: RecordingMutations())
    list.filter = .unread
    #expect(list.visibleRows(rows).map(\.id) == ["a", "c"])
  }

  @Test func filterTitles() {
    #expect(ItemListFilter.allCases.map(\.title) == ["All", "Unread"])
  }
}
