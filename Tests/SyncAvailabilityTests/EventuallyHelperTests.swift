import Foundation
import Testing
@testable import SyncAvailability

/// Pins the module's shared `eventually(timeout:)` wait helper (SyncUnavailableResumeTests.swift),
/// which the gated recovery tests rely on (AUR-76 r4): a never-true condition fails, one that only
/// holds after the deadline passes via the final look, and a true condition is checked once.
@MainActor
struct EventuallyHelperTests {
  @Test
  func neverTrueConditionRecordsAnIssue() async {
    await withKnownIssue {
      try await eventually(timeout: .milliseconds(30)) { false }
    }
  }

  @Test
  func conditionTrueOnlyAfterTheDeadlinePassesOnTheFinalLook() async throws {
    let threshold = ContinuousClock.now + .milliseconds(40)
    var calls = 0
    try await eventually(timeout: .milliseconds(40)) {
      calls += 1
      // Polls before the deadline see false; the final look after it sees true.
      return ContinuousClock.now >= threshold && calls > 1
    }
    #expect(calls >= 2)
  }

  @Test
  func trueConditionIsEvaluatedOnce() async throws {
    var calls = 0
    try await eventually {
      calls += 1
      return true
    }
    #expect(calls == 1)
  }

  /// Pins the timeout path on a clock the test controls, so MainActor starvation in the shared
  /// `swift test` process can't stretch it (AUR-85: a wall-clock bound failed at 2.55 s under load).
  /// Each 5 ms poll sleep advances the clock by exactly 5 ms, so a 50 ms timeout means 10 polls
  /// before the deadline, then the one final look, and no sleep past the deadline.
  @Test
  func timeoutPathPollsAndStopsPromptly() async {
    let clock = StepClock()
    let start = clock.now
    var calls = 0
    await withKnownIssue {
      try await eventually(timeout: .milliseconds(50), clock: clock) {
        calls += 1
        return false
      }
    }
    #expect(calls == 11)
    #expect(start.duration(to: clock.now) == .milliseconds(50))
  }
}

/// A clock whose `sleep` returns immediately after jumping `now` to the requested deadline.
private final class StepClock: Clock, @unchecked Sendable {
  struct Instant: InstantProtocol {
    var offset: Duration
    func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
    func duration(to other: Instant) -> Duration { other.offset - offset }
    static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
  }

  private let lock = NSLock()
  private var current = Instant(offset: .zero)

  var now: Instant { lock.withLock { current } }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    lock.withLock { current = max(current, deadline) }
  }
}
