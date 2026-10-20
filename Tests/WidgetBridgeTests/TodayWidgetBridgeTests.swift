import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 test seam (WidgetBridge snapshot): after a refresh the bridge composes Today with
// TodayComposer, writes a compact snapshot (hero + N cards) to the app-group store and asks
// WidgetKit to reload. Fakes stand in for the library, the app group and WidgetCenter.

private let now = Date(timeIntervalSince1970: 1_791_817_200)
private let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

private func item(
  _ id: String, feed: String = "f1", minutesAgo: Double, image: String? = nil, unread: Bool = true
) -> TodayItem {
  let date = now.addingTimeInterval(-minutesAgo * 60)
  return TodayItem(
    id: id, feedID: feed, title: "T-\(id)", summary: "Summary of \(id)", published: date,
    firstSeenAt: date, imageURL: image, isUnread: unread)
}

private func bridge(
  _ library: FakeTodayLibrary, store: any WidgetSnapshotStoring = InMemoryWidgetSnapshotStore(),
  reloader: SpyTimelineReloader = SpyTimelineReloader(), cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit
) -> TodayWidgetBridge {
  TodayWidgetBridge(
    library: library, store: store, reloader: reloader, clock: FixedTodayClock(now), calendar: utc,
    cardLimit: cardLimit)
}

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

  /// The snapshot is exactly the composer's hero + first N cards, in Today's display order.
  @Test func snapshotIsHeroPlusFirstNCardsOfTheComposedLayout() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1", title: "  Feed One  ")],
      items: (1...9).map { item("i\($0)", minutesAgo: Double($0) * 10) }
        + [item("pic", minutesAgo: 200, image: "https://img.example/p.jpg")])
    let store = InMemoryWidgetSnapshotStore()

    let written = try await bridge(library, store: store).update()

    let layout = TodayComposer.compose(
      TodayLibrarySnapshot(feeds: library.feeds, items: library.items), settings: TodaySettings(),
      now: now, calendar: utc)
    #expect(try store.read() == written)
    #expect(written.generatedAt == now)
    #expect(written.version == TodayWidgetSnapshot.currentVersion)
    #expect(written.hero?.itemID == "pic")  // the composer's image-first hero
    #expect(written.itemIDs == Array(layout.orderedItemIDs.prefix(1 + TodayWidgetSnapshot.defaultCardLimit)))
    #expect(written.cards.count == TodayWidgetSnapshot.defaultCardLimit)
    #expect(written.emptyState == nil)
    let hero = try #require(written.hero)
    #expect(hero == TodayWidgetCard(
      itemID: "pic", feedID: "f1", title: "T-pic", source: "Feed One",
      imageURL: "https://img.example/p.jpg", date: now.addingTimeInterval(-200 * 60)))
  }

  @Test func cardLimitIsConfigurableAndNegativeMeansHeroOnly() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")], items: (1...4).map { item("i\($0)", minutesAgo: Double($0)) })
    #expect(try await bridge(library, cardLimit: 2).update().itemIDs == ["i1", "i2", "i3"])
    #expect(try await bridge(library, cardLimit: -1).update().itemIDs == ["i1"])
  }

  /// Cards keep display order across sections; read items and hidden overflow are left out.
  @Test func cardsFollowSectionOrderAndSkipReadItems() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1", folderID: "z"), TodayFeed(id: "f2", folderID: "a")],
      folders: [TodayFolder(id: "z", name: "Zeta"), TodayFolder(id: "a", name: "Alpha")],
      items: [
        item("z1", feed: "f1", minutesAgo: 1), item("z2", feed: "f1", minutesAgo: 2),
        item("a1", feed: "f2", minutesAgo: 3), item("read", feed: "f2", minutesAgo: 4, unread: false),
      ],
      settings: TodaySettings(sectioning: .folder))
    // Hero z1 (newest), then Alpha's section before Zeta's.
    #expect(try await bridge(library).update().itemIDs == ["z1", "a1", "z2"])
  }

  @Test func unusableImageBecomesATextOnlyCard() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1", title: "   ")],
      items: [item("a", minutesAgo: 1, image: "javascript:alert(1)")])
    let hero = try #require(try await bridge(library).update().hero)
    #expect(hero.imageURL == nil)
    #expect(hero.source == nil)
  }

  /// Nothing to show still replaces the old snapshot, so the widget never shows stale stories.
  @Test(arguments: [
    (FakeTodayLibrary(), TodayWidgetEmptyState.noFeeds),
    (FakeTodayLibrary(feeds: [TodayFeed(id: "f1")]), .noItems),
    (FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1, unread: false)]), .allCaughtUp),
  ])
  func emptyTodayWritesItsEmptyStateAndReloads(library: FakeTodayLibrary, expected: TodayWidgetEmptyState) async throws {
    let stale = TodayWidgetSnapshot(
      generatedAt: now.addingTimeInterval(-3600), hero: TodayWidgetCard(itemID: "old", feedID: "f1", date: now),
      cards: [])
    let store = InMemoryWidgetSnapshotStore(stale)
    let reloader = SpyTimelineReloader()
    await bridge(library, store: store, reloader: reloader).refreshDidWrite()
    let snapshot = try #require(try store.read())
    #expect(snapshot.emptyState == expected)
    #expect(snapshot.hero == nil && snapshot.cards.isEmpty)
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  @Test func asksTheLibraryOnlyForItemsInsideTheSettingsWindow() async throws {
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], settings: TodaySettings(window: 3600))
    try await bridge(library).update()
    #expect(library.cutoffs.all == [now.addingTimeInterval(-3600)])
  }

  @Test func libraryFailureKeepsThePreviousSnapshotAndDoesNotReload() async throws {
    let previous = TodayWidgetSnapshot(generatedAt: now, hero: nil, cards: [], emptyState: .noItems)
    let store = InMemoryWidgetSnapshotStore(previous)
    let reloader = SpyTimelineReloader()
    let library = FakeTodayLibrary(failure: FakeFailure())

    await bridge(library, store: store, reloader: reloader).refreshDidWrite()

    #expect(try store.read() == previous)
    #expect(store.writeCount == 0)
    #expect(reloader.reloadedKinds.isEmpty)
    await #expect(throws: FakeFailure.self) { try await bridge(library).update() }
  }

  @Test func writeFailureDoesNotReload() async throws {
    let reloader = SpyTimelineReloader()
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1)])
    await bridge(library, store: FailingSnapshotStore(), reloader: reloader).refreshDidWrite()
    #expect(reloader.reloadedKinds.isEmpty)
  }

  /// Every post-refresh step rewrites and reloads (two refreshes → two reloads).
  @Test func eachRefreshRewritesAndReloads() async throws {
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let b = bridge(
      FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1)]),
      store: store, reloader: reloader)
    await b.refreshDidWrite()
    await b.refreshDidWrite()
    #expect(store.writeCount == 2)
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today, TodayWidgetKind.today])
  }
}
