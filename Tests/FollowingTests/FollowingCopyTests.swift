import Testing
@testable import Following

struct FollowingCopyTests {
  @Test func unreadCountsReadAsWords() {
    #expect(FollowingCopy.unread(0) == "0 unread")
    #expect(FollowingCopy.unread(1) == "1 unread")
    #expect(FollowingCopy.unread(12) == "12 unread")
  }

  @Test func monogramIsTheFirstLetterUppercased() {
    #expect(FollowingFeed(id: "x", title: "alpha", unreadCount: 0).monogram == "A")
    #expect(FollowingFeed(id: "x", title: "", unreadCount: 0).monogram == "#")
  }
}
