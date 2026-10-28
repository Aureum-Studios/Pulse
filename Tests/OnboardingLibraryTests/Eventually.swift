import Testing

/// Polls `condition` on the MainActor until it holds; records an issue after `timeout`.
///
/// Same contract as SyncAvailabilityTests' `eventually(timeout:)` (pinned there by
/// `EventuallyHelperTests`, AUR-76 r4): `timeout` is a hang guard, not a latency assertion, and a
/// final look after the deadline keeps a starved poll from failing a condition that now holds.
/// Test targets can't share helpers without a test-support module, hence this copy.
@MainActor
func eventually(
  timeout: Duration = .seconds(10),
  sourceLocation: SourceLocation = #_sourceLocation,
  _ condition: @MainActor () async -> Bool
) async throws {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if await condition() { return }
    try await Task.sleep(for: .milliseconds(5))
  }
  if await condition() { return }
  Issue.record("Condition not met within \(timeout)", sourceLocation: sourceLocation)
}
