import FeedHealth
import Foundation
import RefreshCoordinator
import Synchronization
import Testing

// AUR-49: the Following grid redraws its health flags when the shared store changes.
@Suite struct InMemoryHealthStoreTests {
  @Test func eachWriteReportsItsFeedAfterTheValueIsReadable() {
    let seen = Mutex<[String]>([])
    let readBack = Mutex<[Int]>([])
    let current = Mutex<InMemoryRefreshHealthStore?>(nil)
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
