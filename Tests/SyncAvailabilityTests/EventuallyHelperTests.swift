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

  @Test
  func timeoutPathPollsAndStopsPromptly() async {
    var calls = 0
    let start = ContinuousClock.now
    await withKnownIssue {
      try await eventually(timeout: .milliseconds(50)) {
        calls += 1
        return false
      }
    }
    #expect(calls >= 2)
    #expect(ContinuousClock.now - start < .seconds(2))
  }
}
