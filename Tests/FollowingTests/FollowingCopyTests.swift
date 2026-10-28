import FeedHealth
import Foundation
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

  @Test func aFlaggedTileSaysItIsNotUpdating() {
    let problem = FollowingProblem(consecutiveFailures: 3, lastErrorClass: .timeout)
    #expect(FollowingCopy.tileValue(unread: 2, problem: nil) == "2 unread")
    #expect(FollowingCopy.tileValue(unread: 2, problem: problem) == "2 unread, Not updating")
  }

  @Test func theProblemMessageNamesTheFailureCountAndReason() {
    #expect(
      FollowingCopy.problemMessage(FollowingProblem(consecutiveFailures: 4, lastErrorClass: .httpStatus(503)))
        == "The last 4 updates failed: the server returned error 503.")
    #expect(
      FollowingCopy.problemMessage(FollowingProblem(consecutiveFailures: 3, lastErrorClass: nil))
        == "The last 3 updates failed: an unknown error.")
  }

  @Test func aRemovedFeedSaysSoNotNoItems() {
    #expect(FollowingCopy.feedRemoved == "Feed Removed")
    #expect(FollowingCopy.feedRemoved != FollowingCopy.noItems)
    #expect(FollowingCopy.feedRemovedMessage == "You no longer follow this feed.")
  }

  @Test func everyFailureReasonHasItsOwnWords() {
    #expect(FollowingCopy.problemReason(.dns) == "the server couldn’t be found")
    #expect(FollowingCopy.problemReason(.tls) == "a secure connection couldn’t be made")
    #expect(FollowingCopy.problemReason(.timeout) == "the server took too long to respond")
    #expect(FollowingCopy.problemReason(.parse) == "the feed couldn’t be read")
    #expect(FollowingCopy.problemReason(.other) == "an unknown error")
  }

  @Test func lastUpdatedSaysNeverJustNowOrHowLongAgo() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(FollowingCopy.lastUpdated(nil, now: now) == "Updated: Never")
    #expect(FollowingCopy.lastUpdated(now.addingTimeInterval(-30), now: now) == "Updated: Just now")
    #expect(FollowingCopy.lastUpdated(now.addingTimeInterval(-7200), now: now, locale: Locale(identifier: "en_US")) != "Updated: Never")
  }
}
