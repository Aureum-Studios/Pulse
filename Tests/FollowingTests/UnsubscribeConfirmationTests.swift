import Testing
@testable import Following

struct UnsubscribeConfirmationTests {
  private let alpha = FollowingFeed(id: "a", title: "Alpha Daily", unreadCount: 2)
  private let beta = FollowingFeed(id: "b", title: "Beta News", unreadCount: 0)

  @Test func oneFeedIsAskedAboutByName() throws {
    let confirmation = try #require(UnsubscribeConfirmation(feeds: [alpha]))
    #expect(confirmation.feedIDs == ["a"])
    #expect(confirmation.title == "Unsubscribe from “Alpha Daily”?")
    #expect(confirmation.confirmLabel == "Unsubscribe")
    #expect(confirmation.message.contains("Starred and Read Later items stay in Saved"))
  }

  @Test func severalFeedsAreAskedAboutByCount() throws {
    let confirmation = try #require(UnsubscribeConfirmation(feeds: [beta, alpha, beta]))
    #expect(confirmation.feedIDs == ["a", "b"])
    #expect(confirmation.title == "Unsubscribe from 2 feeds?")
    #expect(confirmation.confirmLabel == "Unsubscribe from 2 Feeds")
  }

  @Test func noFeedsNeedsNoConfirmation() {
    #expect(UnsubscribeConfirmation(feeds: []) == nil)
  }

  @Test func theSelectionDropsFeedsThatAreGone() {
    #expect(FollowingSelection.pruned(["a", "gone"], to: [alpha, beta]) == ["a"])
  }

  @Test func selectAllTogglesBetweenEveryFeedAndNone() {
    #expect(FollowingSelection.toggledAll(["a"], in: [alpha, beta]) == ["a", "b"])
    #expect(FollowingSelection.toggledAll(["a", "b"], in: [alpha, beta]) == [])
  }
}
