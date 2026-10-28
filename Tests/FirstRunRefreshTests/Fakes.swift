import Onboarding
import SyncAvailability
import Testing

/// A library read the test controls; counts reads.
@MainActor
final class FakePresence: SubscriptionPresenceChecking {
  struct ReadFailed: Error {}
  var hasFeeds: Bool
  var fails = false
  private(set) var reads = 0

  init(hasFeeds: Bool, fails: Bool = false) {
    self.hasFeeds = hasFeeds
    self.fails = fails
  }

  func hasSubscriptions() throws -> Bool {
    reads += 1
    if fails { throw ReadFailed() }
    return hasFeeds
  }
}

/// Counts refreshes. With `parksFirst`, the first call waits for `release()`; `untilRunning()`
/// returns once it does (bounded by the suites' time limit, so a wrong implementation fails
/// instead of hanging).
@MainActor
final class RecordingRefresh {
  private(set) var calls = 0
  private let parksFirst: Bool
  private var parked: CheckedContinuation<Void, Never>?
  private let started: AsyncStream<Void>
  private let didStart: AsyncStream<Void>.Continuation

  init(parksFirst: Bool = false) {
    self.parksFirst = parksFirst
    (started, didStart) = AsyncStream<Void>.makeStream()
  }

  func run() async {
    calls += 1
    guard parksFirst, calls == 1 else { return }
    didStart.yield()
    await withCheckedContinuation { parked = $0 }
  }

  func untilRunning() async {
    for await _ in started { return }
  }

  func release() {
    parked?.resume()
    parked = nil
  }
}

@MainActor
final class FakeCompletionStore: FirstRunCompletionStoring {
  var isCompleted: Bool
  init(completed: Bool = false) { isCompleted = completed }
  func markCompleted() { isCompleted = true }
}
