import FeedHealth
import Foundation
import RefreshCoordinator
import Testing

// AUR-49: the Following grid redraws its health flags when the shared store changes.
@Suite struct InMemoryHealthStoreTests {
  /// `Mutex` needs macOS 15; the package supports 14.
  final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&value) } }
  }

  @Test func eachWriteReportsItsFeedAfterTheValueIsReadable() {
    let seen = Locked<[String]>([])
    let readBack = Locked<[Int]>([])
    let current = Locked<InMemoryRefreshHealthStore?>(nil)
    let store = InMemoryRefreshHealthStore { id in
      seen.withLock { $0.append(id) }
      // Called outside the lock: reading back from the callback doesn't deadlock.
      let store = current.withLock { $0 }
      readBack.withLock { $0.append(store?.health(for: id).consecutiveFailures ?? -1) }
    }
    current.withLock { $0 = store }
    var health = FeedHealth()
    FeedHealthTracker().recordFailure(&health, .timeout, at: Date(timeIntervalSince1970: 0))
    store.setHealth(health, for: "a")
    store.setHealth(FeedHealth(), for: "b")
    #expect(seen.withLock { $0 } == ["a", "b"])
    #expect(readBack.withLock { $0 } == [1, 0])
  }
}
