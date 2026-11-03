import Foundation
import Testing
@testable import SyncAvailability

/// Pins the module's shared `eventually(timeout:pollInterval:clock:sourceLocation:_:)` wait helper
/// (Eventually.swift), which the gated recovery tests rely on (AUR-76 r4): a never-true condition
/// fails, one that only holds after the deadline passes via the final look, a true condition is
/// checked once, and on an injected clock the timeout path polls until the deadline, takes one final
/// look and stops (AUR-85).
/// The suite time limit turns a helper that stops stopping into a named failure instead of a hang.
@MainActor
@Suite(.timeLimit(.minutes(1)))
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
  /// Each poll sleep advances the clock by exactly `pollInterval`, so with a timeout that is a whole
  /// number of intervals the helper polls `timeout / pollInterval` times before the deadline, then
  /// takes the one final look, and never sleeps past the deadline. The expected counts are literal
  /// and the intervals differ, so a helper that ignores `pollInterval` fails at least one case (AUR-87).
  @Test(arguments: [(pollIntervalMs: 5, expectedCalls: 11), (pollIntervalMs: 10, expectedCalls: 6)])
  func timeoutPathPollsAndStopsPromptly(pollIntervalMs: Int, expectedCalls: Int) async {
    let timeout = Duration.milliseconds(50)
    let pollInterval = Duration.milliseconds(pollIntervalMs)
    let clock = StepClock()
    let start = clock.now
    var calls = 0
    await withKnownIssue {
      try await eventually(timeout: timeout, pollInterval: pollInterval, clock: clock) {
        calls += 1
        return false
      }
    }
    #expect(calls == expectedCalls)
    #expect(start.duration(to: clock.now) == timeout)
  }
}

/// A manual clock for one test. `sleep` never suspends: after a cancellation check (so the suite
/// time limit can stop a runaway loop) it jumps `now` to the requested deadline and returns
/// immediately.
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
    try Task.checkCancellation()
    lock.withLock { current = max(current, deadline) }
  }
}
