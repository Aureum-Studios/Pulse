import FeedHealth
import Foundation
@testable import RefreshCoordinator

struct FakeError: Error, Equatable { let tag: String }

/// Records calls and lets each feed succeed, fail, or block until released.
actor FakeFeedRefresher: FeedRefreshing {
  private(set) var calls: [String] = []
  private(set) var inFlight = 0
  private(set) var maxInFlight = 0
  private var failing: Set<String> = []
  private var gate: [(UUID, CheckedContinuation<Void, Never>)] = []
  private var gateFeed: [UUID: String] = [:]
  private var gated = false
  private let ignoresCancellation: Bool

  /// `ignoresCancellation`: models a refresher slow to honour cancel (e.g. mid SwiftData save).
  init(failing: Set<String> = [], gated: Bool = false, ignoresCancellation: Bool = false) {
    self.failing = failing
    self.gated = gated
    self.ignoresCancellation = ignoresCancellation
  }

  func refresh(_ feed: RefreshFeed) async throws {
    calls.append(feed.id)
    inFlight += 1
    maxInFlight = max(maxInFlight, inFlight)
    defer { inFlight -= 1 }
    if gated && ignoresCancellation {
      await withCheckedContinuation { c in gate.append((UUID(), c)) }
      if failing.contains(feed.id) { throw FakeError(tag: feed.id) }
      return
    }
    if gated {
      // Like a real fetch, a blocked refresh gives up when its task is cancelled.
      let id = UUID()
      gateFeed[id] = feed.id
      await withTaskCancellationHandler {
        await withCheckedContinuation { c in
          if Task.isCancelled { c.resume() } else { gate.append((id, c)) }
        }
      } onCancel: {
        Task { await self.open(id) }
      }
    } else {
      await Task.yield()
    }
    try Task.checkCancellation()
    if failing.contains(feed.id) { throw FakeError(tag: feed.id) }
  }

  var waitingCount: Int { gate.count }

  /// Changes which feeds fail from now on (e.g. a broken feed that recovers).
  func setFailing(_ ids: Set<String>) { failing = ids }

  private func open(_ id: UUID) {
    if let i = gate.firstIndex(where: { $0.0 == id }) { gate.remove(at: i).1.resume() }
  }

  /// Releases the blocked refresh of `feedID` only.
  func release(_ feedID: String) {
    guard let i = gate.firstIndex(where: { gateFeed[$0.0] == feedID }) else { return }
    let (id, continuation) = gate.remove(at: i)
    gateFeed[id] = nil
    continuation.resume()
  }

  /// Releases the oldest blocked refresh only.
  func releaseFirst() {
    if !gate.isEmpty { gate.removeFirst().1.resume() }
  }

  func releaseAll() {
    gated = false
    let g = gate
    gate = []
    g.forEach { $0.1.resume() }
  }
}

final class FakeHealthStore: RefreshHealthStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var records: [String: FeedHealth] = [:]
  func health(for feedID: String) -> FeedHealth {
    lock.withLock { records[feedID] ?? FeedHealth() }
  }
  func setHealth(_ health: FeedHealth, for feedID: String) {
    lock.withLock { records[feedID] = health }
  }
}

func feeds(_ ids: String...) -> [RefreshFeed] {
  ids.map { RefreshFeed(id: $0, url: URL(string: "https://\($0).example/feed")!) }
}

/// Polls until `condition` holds (bounded) so tests don't depend on scheduling luck.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
  for _ in 0..<2000 {
    if await condition() { return true }
    await Task.yield()
    try? await Task.sleep(nanoseconds: 1_000_000)
  }
  return false
}

/// Blocks callers until opened; ignores cancellation on purpose.
actor Gate {
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var isOpen = false
  var waiting: Int { waiters.count }
  func wait() async {
    if isOpen { return }
    await withCheckedContinuation { waiters.append($0) }
  }
  func open() {
    isOpen = true
    waiters.forEach { $0.resume() }
    waiters = []
  }
}
