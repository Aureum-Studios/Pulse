import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 r1 B1 (reviewer probe P1): post-refresh steps can run concurrently (a batch and a Retry
// Now or pull catch-up step). A compose that read the library earlier must never overwrite the
// snapshot of one that read it later.

private let now = Date(timeIntervalSince1970: 1_791_817_200)

private func item(_ id: String, minutesAgo: Double = 1) -> TodayItem {
  let date = now.addingTimeInterval(-minutesAgo * 60)
  return TodayItem(id: id, feedID: "f1", title: "T-\(id)", published: date, firstSeenAt: date)
}

struct TodayWidgetBridgeOrderingTests {
  @Test func anOlderComposeFinishingLastDoesNotOverwriteANewerSnapshot() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("old")])
    let store = InMemoryWidgetSnapshotStore()
    let bridge = TodayWidgetBridge(
      library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now))

    let first = Task { await bridge.refreshDidWrite() }  // reads "old", then is held
    #expect(await eventually { await library.arrivedAtGate == 1 })
    await library.set([item("old"), item("new", minutesAgo: 0.5)])  // a later refresh wrote "new"
    let second = Task { await bridge.refreshDidWrite() }
    // Without serialisation the second compose finishes here, before the first is released.
    _ = await eventually { (try? store.read())?.cards.isEmpty == false }
    await library.release(1)
    await first.value
    await second.value

    let snapshot = try #require(try store.read())
    let ids = [snapshot.hero?.itemID].compactMap { $0 } + snapshot.cards.map(\.itemID)
    #expect(ids.contains("new"), "stale compose overwrote newer snapshot")
  }
}
