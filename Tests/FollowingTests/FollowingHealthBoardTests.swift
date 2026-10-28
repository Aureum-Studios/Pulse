import FeedHealth
@testable import Following
import Foundation
import Observation
import Testing

/// `Mutex` needs macOS 15; the package supports 14.
private final class Locked<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value
  init(_ value: Value) { self.value = value }
  func withLock<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&value) } }
}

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
    let records = Locked<[String: FeedHealth]>(["ok": FeedHealth(), "flaky": failing(threshold - 1), "down": failing(threshold)])
    let board = FollowingHealthBoard(tracker: tracker) { id in records.withLock { $0[id] ?? FeedHealth() } }
    #expect(board.problem(for: "ok") == nil)
    #expect(board.problem(for: "flaky") == nil)
    #expect(board.problem(for: "down") == FollowingProblem(consecutiveFailures: threshold, lastErrorClass: .httpStatus(503)))
    #expect(board.problem(for: "unknown") == nil)
  }

  @Test func aRecoveredFeedLosesItsFlag() {
    let records = Locked<[String: FeedHealth]>(["down": failing(5)])
    let board = FollowingHealthBoard(tracker: tracker) { id in records.withLock { $0[id] ?? FeedHealth() } }
    #expect(board.problem(for: "down") != nil)
    var health = records.withLock { $0["down"]! }
    tracker.recordSuccess(&health, at: Date(timeIntervalSince1970: 10))
    records.withLock { $0["down"] = health }
    board.healthDidChange()
    #expect(board.problem(for: "down") == nil)
  }

  /// B3: a view that read a flag is invalidated by every health write (how flags go live without a
  /// relaunch), even when the flag itself reads the store live. Fails if `problem(for:)` stops
  /// reading `revision` or `healthDidChange()` stops changing it.
  @Test func eachHealthWriteRedrawsWhatReadAFlag() {
    let board = FollowingHealthBoard(tracker: tracker) { _ in FeedHealth() }
    let redraws = Locked(0)
    func observe() {
      withObservationTracking { _ = board.problem(for: "any") } onChange: { redraws.withLock { $0 += 1 } }
    }
    observe()
    #expect(redraws.withLock { $0 } == 0)
    let before = board.revision
    board.healthDidChange()
    #expect(redraws.withLock { $0 } == 1)
    // Observation fires on any write, even an unchanged value; the revision has to move too.
    #expect(board.revision != before)
    observe()
    board.healthDidChange()
    #expect(redraws.withLock { $0 } == 2)
  }
}
