import Foundation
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
  private var requestWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

  func refetchContent(for reference: ReaderItemReference) async throws -> ReaderContent? {
    let index = requestedIDs.count
    requestedIDs.append(reference.id)
    return try await withCheckedThrowingContinuation { continuation in
      pending[index] = continuation
      let ready = requestWaiters.filter { $0.count <= requestedIDs.count }
      requestWaiters.removeAll { $0.count <= requestedIDs.count }
      ready.forEach { $0.continuation.resume() }
    }
  }

  /// Waits until at least `count` requests have started.
  func waitUntilRequested(count: Int = 1) async {
    if requestedIDs.count >= count { return }
    await withCheckedContinuation { requestWaiters.append((count, $0)) }
  }

  /// Finishes the most recent pending request (or request `index`, 0-based).
  func finish(_ index: Int? = nil, with result: Result<ReaderContent?, any Error>) {
    guard let key = index ?? pending.keys.max(), let continuation = pending.removeValue(forKey: key) else { return }
    continuation.resume(with: result)
  }
}
