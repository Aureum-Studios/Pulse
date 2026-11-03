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

    await bridge.refreshAndSettle()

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
      thumbnailFileName: nil, date: now.addingTimeInterval(-200 * 60)))  // no thumbnail store: no file
  }

  @Test func cardLimitIsConfigurableAndNegativeMeansHeroOnly() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")], items: (1...4).map { item("i\($0)", minutesAgo: Double($0)) })
    #expect(try await bridge(library, cardLimit: 2).update().itemIDs == ["i1", "i2", "i3"])
    #expect(try await bridge(library, cardLimit: -1).update().itemIDs == ["i1"])
  }

  /// Cards keep display order across sections; read items are left out.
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
    #expect(hero.thumbnailFileName == nil)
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
    await bridge(library, store: store, reloader: reloader).refreshAndSettle()
    let snapshot = try #require(try store.read())
    #expect(snapshot.emptyState == expected)
    #expect(snapshot.hero == nil && snapshot.cards.isEmpty)
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  @Test func readsTheLibraryAtTheClocksNow() async throws {
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")])
    try await bridge(library).update()
    #expect(library.reads.all == [now])
  }

  /// Cards a section cap hid stay out of the widget (reviewer P4).
  @Test func cardsHiddenByASectionCapAreLeftOut() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")], items: (1...5).map { item("i\($0)", minutesAgo: Double($0)) },
      settings: TodaySettings(maxCardsPerSection: 1))
    #expect(try await bridge(library).update().itemIDs == ["i1", "i2"])
  }

  /// The file the bridge writes holds no summaries or HTML (reviewer P2), only the compact fields.
  @Test func theWrittenFileCarriesNoSummaryOrHTML() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-json-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileWidgetSnapshotStore(directory: dir)
    var a = item("a", minutesAgo: 1, image: "https://img.example/a.png")
    a.summary = "<p>SECRET-SUMMARY <script>x</script></p>"
    var b = item("b", minutesAgo: 2)
    b.summary = "SECRET-2"
    try await bridge(FakeTodayLibrary(feeds: [TodayFeed(id: "f1", title: "Feed")], items: [a, b]), store: store).update()

    let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
    #expect(!raw.contains("SECRET"))
    #expect(!raw.contains("<"))
    let json = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
    #expect(Set(json.keys) == ["version", "generatedAt", "hero", "cards"])
    let hero = try #require(json["hero"] as? [String: Any])
    // No thumbnail store, so no thumbnail; never the remote image URL (PQ2).
    #expect(Set(hero.keys) == ["itemID", "feedID", "title", "source", "date"])
    #expect(!raw.contains("img.example"))
    let cards = try #require(json["cards"] as? [[String: Any]])
    #expect(cards.map { $0["itemID"] as? String } == ["b"])
  }

  @Test func libraryFailureKeepsThePreviousSnapshotAndDoesNotReload() async throws {
    let previous = TodayWidgetSnapshot(generatedAt: now, hero: nil, cards: [], emptyState: .noItems)
    let store = InMemoryWidgetSnapshotStore(previous)
    let reloader = SpyTimelineReloader()
    let library = FakeTodayLibrary(failure: FakeFailure())

    await bridge(library, store: store, reloader: reloader).refreshAndSettle()

    #expect(try store.read() == previous)
    #expect(store.writeCount == 0)
    #expect(reloader.reloadedKinds.isEmpty)
    await #expect(throws: FakeFailure.self) { try await bridge(library).update() }
  }

  @Test func writeFailureDoesNotReload() async throws {
    let reloader = SpyTimelineReloader()
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1)])
    await bridge(library, store: FailingSnapshotStore(), reloader: reloader).refreshAndSettle()
    #expect(reloader.reloadedKinds.isEmpty)
  }

  /// Unchanged content (only generatedAt differs) is rewritten but not reloaded (r1 O1).
  @Test func unchangedContentIsRewrittenWithoutAReload() async throws {
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1)])
    let clock = SteppingClock(now)
    let b = TodayWidgetBridge(library: library, store: store, reloader: reloader, clock: clock, calendar: utc)
    await b.refreshAndSettle()
    clock.advance(by: 60)
    await b.refreshAndSettle()
    #expect(store.writeCount == 2)
    #expect(try store.read()?.generatedAt == now.addingTimeInterval(60))
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  /// Changed content is written and reloaded each time (r1 O1).
  @Test func changedContentReloads() async throws {
    let store = InMemoryWidgetSnapshotStore()
    let reloader = SpyTimelineReloader()
    let library = MutableTodayLibrary([item("a", minutesAgo: 1)])
    let b = TodayWidgetBridge(library: library, store: store, reloader: reloader, clock: FixedTodayClock(now), calendar: utc)
    await b.refreshAndSettle()
    library.set([item("a", minutesAgo: 1), item("b", minutesAgo: 0.5)])
    await b.refreshAndSettle()
    library.set([item("b", minutesAgo: 0.5)])  // "a" was read
    await b.refreshAndSettle()
    #expect(store.writeCount == 3)
    #expect(reloader.reloadedKinds == Array(repeating: TodayWidgetKind.today, count: 3))
  }

  /// A previous snapshot that can't be read counts as changed.
  @Test func unreadablePreviousSnapshotStillReloads() async throws {
    let reloader = SpyTimelineReloader()
    let store = UnreadableSnapshotStore()
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1)])
    await bridge(library, store: store, reloader: reloader).refreshAndSettle()
    await bridge(library, store: store, reloader: reloader).refreshAndSettle()
    #expect(reloader.reloadedKinds.count == 2)
  }
}
