import Testing

/// Polls `condition` on the MainActor until it holds.
///
/// `timeout` is a hang guard, not a latency assertion. Every condition awaited here is reached
/// deterministically once the queued MainActor work runs, but on Apple platforms `swift test` runs all
/// test targets in one process, so these waits share the MainActor with the SwiftData-heavy SyncStore
/// suites and stretch with that contention (from ~6 ms alone to hundreds of ms under load). Keep the
/// default generous; a failure means the condition never became true, and `sourceLocation` points
/// at the awaiting call site.
///
/// `pollInterval` and `clock` exist so EventuallyHelperTests can pin the poll-then-stop contract on a
/// clock it controls; real call sites keep the defaults (5 ms on `ContinuousClock`).
/// `pollInterval` must be positive; a zero or negative value traps (precondition).
@MainActor
func eventually(
  timeout: Duration = .seconds(10),
  pollInterval: Duration = .milliseconds(5),
  clock: some Clock<Duration> = ContinuousClock(),
  sourceLocation: SourceLocation = #_sourceLocation,
  _ condition: @MainActor () async -> Bool
) async throws {
  precondition(pollInterval > .zero, "pollInterval must be positive")
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if await condition() { return }
    try await clock.sleep(for: pollInterval)
  }
  // One last look, so a poll starved past the deadline can't fail a condition that now holds.
  if await condition() { return }
  Issue.record("Condition not met within \(timeout)", sourceLocation: sourceLocation)
}
