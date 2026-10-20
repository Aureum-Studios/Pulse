import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 test seam (WidgetBridge snapshot): after a refresh the bridge composes Today with
// TodayComposer, writes a compact snapshot (hero + N cards) to the app-group store and asks
// WidgetKit to reload. Fakes stand in for the library, the app group and WidgetCenter.

private let now = Date(timeIntervalSince1970: 1_791_817_200)

struct TodayWidgetBridgeTests {
  @Test func refreshWritesHeroAndCardsThenReloadsTodayTimelines() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1", title: "Feed One")],
      items: [
        TodayItem(id: "a", feedID: "f1", title: "A", published: now.addingTimeInterval(-60),
                  firstSeenAt: now.addingTimeInterval(-60), imageURL: "https://img.example/a.jpg"),
        TodayItem(id: "b", feedID: "f1", title: "B", published: now.addingTimeInterval(-120),
                  firstSeenAt: now.addingTimeInterval(-120)),
      ])
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(
      library: library, store: store, reloader: reloader, clock: FixedTodayClock(now))

    await bridge.refreshDidWrite()

    let snapshot = try #require(try store.read())
    #expect(snapshot.hero?.itemID == "a")
    #expect(snapshot.cards.map(\.itemID) == ["b"])
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }
}
