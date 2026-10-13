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

/// Holds each request open until `finish(with:)`, so tests can observe the in-flight state.
actor GatedRefetcher: ReaderContentRefetching {
  private(set) var requestedIDs: [String] = []
  private var pending: CheckedContinuation<ReaderContent?, any Error>?
  private var requestWaiters: [CheckedContinuation<Void, Never>] = []

  func refetchContent(for reference: ReaderItemReference) async throws -> ReaderContent? {
    requestedIDs.append(reference.id)
    return try await withCheckedThrowingContinuation { continuation in
      pending = continuation
      requestWaiters.forEach { $0.resume() }
      requestWaiters.removeAll()
    }
  }

  func waitUntilRequested() async {
    if pending != nil { return }
    await withCheckedContinuation { requestWaiters.append($0) }
  }

  func finish(with result: Result<ReaderContent?, any Error>) {
    pending?.resume(with: result)
    pending = nil
  }
}
