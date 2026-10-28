import Foundation
import Testing
@testable import Following

struct FeedDetailTests {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  private func item(_ id: String, hoursAgo: Double, unread: Bool) -> FollowingItem {
    FollowingItem(id: id, title: id, date: t0.addingTimeInterval(-hoursAgo * 3600), isUnread: unread)
  }

  @Test func itemsAreNewestFirstWithEqualDatesByID() {
    let items = [item("old", hoursAgo: 5, unread: false), item("b", hoursAgo: 1, unread: true),
                 item("new", hoursAgo: 0, unread: true), item("a", hoursAgo: 1, unread: false)]
    #expect(FeedDetail.rows(items, filter: .all).map(\.id) == ["new", "a", "b", "old"])
  }

  @Test func theUnreadFilterKeepsOnlyUnreadItemsInTheSameOrder() {
    let items = [item("r", hoursAgo: 0, unread: false), item("u2", hoursAgo: 2, unread: true),
                 item("u1", hoursAgo: 1, unread: true)]
    #expect(FeedDetail.rows(items, filter: .unread).map(\.id) == ["u1", "u2"])
    #expect(FeedDetail.rows([item("r", hoursAgo: 0, unread: false)], filter: .unread).isEmpty)
  }

  @Test func markAllReadIsOfferedOnlyWithSomethingUnread() {
    #expect(FeedDetail.canMarkAllRead([item("u", hoursAgo: 0, unread: true)]))
    #expect(!FeedDetail.canMarkAllRead([item("r", hoursAgo: 0, unread: false)]))
    #expect(!FeedDetail.canMarkAllRead([]))
  }

  @Test func blankTitlesReadUntitled() {
    #expect(FollowingItem.displayTitle("  Hello \n") == "Hello")
    #expect(FollowingItem.displayTitle("  ") == "Untitled")
    #expect(FollowingItem.displayTitle(nil) == "Untitled")
  }
}
