import FeedHealth
import Following
import Foundation
import Synchronization
import Testing

@MainActor
@Suite struct FollowingHealthBoardTests {
  private let tracker = FeedHealthTracker()

  private func failing(_ times: Int) -> FeedHealth {
    var health = FeedHealth()
    for _ in 0..<times { tracker.recordFailure(&health, .httpStatus(503), at: Date(timeIntervalSince1970: 0)) }
    return health
  }

  @Test func aFeedIsFlaggedOnceItFailsAsOftenAsTheBannerNeeds() {
    let threshold = tracker.policy.bannerThreshold
    let records = Mutex<[String: FeedHealth]>(["ok": FeedHealth(), "flaky": failing(threshold - 1), "down": failing(threshold)])
    let board = FollowingHealthBoard(tracker: tracker) { id in records.withLock { $0[id] ?? FeedHealth() } }
    #expect(board.problem(for: "ok") == nil)
    #expect(board.problem(for: "flaky") == nil)
    #expect(board.problem(for: "down") == FollowingProblem(consecutiveFailures: threshold, lastErrorClass: .httpStatus(503)))
    #expect(board.problem(for: "unknown") == nil)
  }

  @Test func aRecoveredFeedLosesItsFlag() {
    let records = Mutex<[String: FeedHealth]>(["down": failing(5)])
    let board = FollowingHealthBoard(tracker: tracker) { id in records.withLock { $0[id] ?? FeedHealth() } }
    #expect(board.problem(for: "down") != nil)
    var health = records.withLock { $0["down"]! }
    tracker.recordSuccess(&health, at: Date(timeIntervalSince1970: 10))
    records.withLock { $0["down"] = health }
    board.healthDidChange()
    #expect(board.problem(for: "down") == nil)
  }
}
