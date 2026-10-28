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

    let first = Task { await bridge.refreshAndSettle() }  // reads "old", then is held
    #expect(await eventually { await library.arrivedAtGate == 1 })
    await library.set([item("old"), item("new", minutesAgo: 0.5)])  // a later refresh wrote "new"
    let second = Task { await bridge.refreshAndSettle() }
    #expect(await eventually { await bridge.hasQueuedUpdate })  // waits for the held compose
    #expect(await library.calls == 1)
    await library.release(1)
    await first.value
    await second.value

    let snapshot = try #require(try store.read())
    #expect(snapshot.itemIDs.contains("new"), "stale compose overwrote newer snapshot")
    #expect(await library.calls == 2)
  }

  /// Steps arriving while one compose runs share one queued compose, which reads after all of them.
  @Test func overlappingStepsCoalesceIntoOneLaterCompose() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a")])
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(library: library, store: store, reloader: reloader, clock: FixedTodayClock(now))

    let first = Task { await bridge.refreshAndSettle() }
    #expect(await eventually { await library.arrivedAtGate == 1 })
    let second = Task { try await bridge.update() }
    #expect(await eventually { await bridge.hasQueuedUpdate })
    let third = Task { try await bridge.update() }
    let fourth = Task { try await bridge.update() }
    #expect(await eventually { await bridge.joinCount == 2 })
    await library.set([item("a"), item("b", minutesAgo: 0.5)])  // written after every call began
    await library.release(1)
    await first.value
    let results = try await [second.value, third.value, fourth.value]

    #expect(await library.calls == 2)  // the held compose + one shared compose
    #expect(results.allSatisfy { $0 == results[0] })
    #expect(results[0].itemIDs == ["b", "a"])
    #expect(try store.read() == results[0])
    #expect(store.writeCount == 2)
    #expect(reloader.reloadedKinds.count == 2)
  }

  /// P1 run many times in one process, so a scheduling-dependent pass would show up.
  @Test(arguments: 1...25)
  func anOlderComposeNeverWinsRepeated(_ run: Int) async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("old")])
    let store = InMemoryWidgetSnapshotStore()
    let bridge = TodayWidgetBridge(
      library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now))
    let first = Task { await bridge.refreshAndSettle() }
    #expect(await eventually { await library.arrivedAtGate == 1 })
    await library.set([item("old"), item("new", minutesAgo: 0.5)])
    let second = Task { await bridge.refreshAndSettle() }
    #expect(await eventually { await bridge.hasQueuedUpdate })
    await library.release(1)
    await first.value
    await second.value
    #expect(try store.read()?.itemIDs.contains("new") == true, "run \(run)")
  }
}
