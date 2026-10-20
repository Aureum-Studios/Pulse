import Foundation
import Testing
@testable import ReaderPresentation

actor ScriptedRefetcher: ReaderContentRefetching {
  private(set) var requests: [ReaderItemReference] = []
  private var result: Result<ReaderContent?, any Error>

  init(result: Result<ReaderContent?, any Error> = .success(nil)) { self.result = result }

  func setResult(_ result: Result<ReaderContent?, any Error>) { self.result = result }

  func refetchContent(for reference: ReaderItemReference) async throws -> ReaderContent? {
    requests.append(reference)
    return try result.get()
  }
}

/// Holds each request open until it is finished, so tests can observe in-flight states and
/// complete overlapping requests in any order.
actor GatedRefetcher: ReaderContentRefetching {
  private(set) var requestedIDs: [String] = []
  private var pending: [Int: CheckedContinuation<ReaderContent?, any Error>] = [:]

  func refetchContent(for reference: ReaderItemReference) async throws -> ReaderContent? {
    let index = requestedIDs.count
    requestedIDs.append(reference.id)
    return try await withCheckedThrowingContinuation { pending[index] = $0 }
  }

  /// Waits until at least `count` requests have started. Bounded: a request that never starts (e.g.
  /// a regression that makes `retry()` a no-op) records a failure instead of hanging the run.
  func waitUntilRequested(
    count: Int = 1, timeout: Duration = .seconds(10), sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while requestedIDs.count < count {
      guard ContinuousClock.now < deadline else {
        Issue.record("only \(requestedIDs.count) of \(count) re-fetch requests started", sourceLocation: sourceLocation)
        return
      }
      try? await Task.sleep(for: .milliseconds(1))
    }
  }

  /// Finishes the most recent pending request (or request `index`, 0-based).
  func finish(_ index: Int? = nil, with result: Result<ReaderContent?, any Error>) {
    guard let key = index ?? pending.keys.max(), let continuation = pending.removeValue(forKey: key) else { return }
    continuation.resume(with: result)
  }
}
