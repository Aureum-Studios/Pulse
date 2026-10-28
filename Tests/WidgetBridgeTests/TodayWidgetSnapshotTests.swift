import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 r1: the snapshot takes Today's single order rule (TodayLayout.orderedCards: hero first,
// duplicates dropped, first wins) and the composer's effective date and calendar.

private let now = Date(timeIntervalSince1970: 1_791_817_200)  // 2026-10-12 15:00 UTC

private func card(_ id: String, minutesAgo: Double, style: TodayCardStyle = .standard) -> TodayCard {
  TodayCard(itemID: id, feedID: "f1", date: now.addingTimeInterval(-minutesAgo * 60), style: style)
}

private func calendar(_ zone: String) -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: zone)!
  return c
}

struct TodayWidgetSnapshotTests {
  /// Kills "no dedupe" (r1 M13): a card repeated in the layout appears once, at its first place.
  @Test func duplicateCardsInTheLayoutAppearOnceInLayoutOrder() {
    let hero = card("h", minutesAgo: 1, style: .hero)
    let layout = TodayLayout(
      generatedAt: now, hero: hero,
      sections: [
        TodaySection(kind: .folder(id: "a", name: "A"), cards: [card("x", minutesAgo: 2), card("h", minutesAgo: 1)]),
        TodaySection(kind: .folder(id: "b", name: "B"), cards: [card("x", minutesAgo: 2), card("y", minutesAgo: 3)]),
      ])
    let snapshot = TodayWidgetSelection(layout: layout, cardLimit: 5).snapshot()
    #expect(snapshot.itemIDs == ["h", "x", "y"])
    #expect(snapshot.itemIDs == layout.orderedItemIDs)
  }

  /// Kills "hero not dropped / hero dropped twice" (r1 M12): cards start right after the hero.
  @Test func cardsStartRightAfterTheHero() {
    let layout = TodayLayout(
      generatedAt: now, hero: card("h", minutesAgo: 1, style: .hero),
      sections: [TodaySection(kind: .unfiled, cards: [card("a", minutesAgo: 2), card("b", minutesAgo: 3)])])
    let snapshot = TodayWidgetSelection(layout: layout, cardLimit: 1).snapshot()
    #expect(snapshot.hero?.itemID == "h")
    #expect(snapshot.cards.map(\.itemID) == ["a"])
  }

  @Test func emptyLayoutHasNoHeroOrCards() {
    let snapshot = TodayWidgetSelection(
      layout: TodayLayout(generatedAt: now, hero: nil, sections: [], emptyState: .noItems), cardLimit: 5
    ).snapshot()
    #expect(snapshot.hero == nil && snapshot.cards.isEmpty && snapshot.emptyState == .noItems)
  }

  /// Kills "card date = firstSeenAt" (r1 M27): the card carries Today's effective date.
  @Test func cardDateIsTheEffectiveDate() async throws {
    let published = now.addingTimeInterval(-2 * 3600)
    let futurePublished = now.addingTimeInterval(3600)
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: [
        TodayItem(id: "early", feedID: "f1", published: published, firstSeenAt: now.addingTimeInterval(-60)),
        TodayItem(id: "future", feedID: "f1", published: futurePublished, firstSeenAt: now.addingTimeInterval(-30)),
      ])
    let snapshot = try await TodayWidgetBridge(
      library: library, store: InMemoryWidgetSnapshotStore(), reloader: SpyTimelineReloader(),
      clock: FixedTodayClock(now), calendar: calendar("UTC")
    ).update()
    let byID = Dictionary(uniqueKeysWithValues: ([snapshot.hero].compactMap { $0 } + snapshot.cards).map { ($0.itemID, $0.date) })
    #expect(byID["early"] == published)  // published before it was first seen
    #expect(byID["future"] == now.addingTimeInterval(-30))  // future date clamps to firstSeenAt
  }

  /// Kills "injected calendar ignored" (r1 M09). In `.both` mode the calendar decides each item's
  /// day bucket, and so the order. 12:00 UTC is "earlier today" in UTC but "yesterday" in UTC+11
  /// (23:00 the previous day), while 13:00 UTC is today in both.
  @Test func theInjectedCalendarDecidesDayBuckets() async throws {
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "z", folderID: "Z"), TodayFeed(id: "a", folderID: "A")],
      folders: [TodayFolder(id: "Z", name: "Zeta"), TodayFolder(id: "A", name: "Alpha")],
      items: [
        TodayItem(id: "hero", feedID: "z", published: now.addingTimeInterval(-60), firstSeenAt: now.addingTimeInterval(-60)),
        TodayItem(id: "z13", feedID: "z", published: now.addingTimeInterval(-2 * 3600), firstSeenAt: now),
        TodayItem(id: "a12", feedID: "a", published: now.addingTimeInterval(-3 * 3600), firstSeenAt: now),
      ],
      settings: TodaySettings(sectioning: .both))
    func order(_ zone: String) async throws -> [String] {
      try await TodayWidgetBridge(
        library: library, store: InMemoryWidgetSnapshotStore(), reloader: SpyTimelineReloader(),
        clock: FixedTodayClock(now), calendar: calendar(zone)
      ).update().itemIDs
    }
    #expect(try await order("UTC") == ["hero", "a12", "z13"])  // same bucket: Alpha before Zeta
    #expect(try await order("Etc/GMT-11") == ["hero", "z13", "a12"])  // today before yesterday
  }

  /// Thumbnail sources keep the http(s)-only rule and never carry credentials (r1 O7, PQ2); the
  /// rest of the URL is kept.
  @Test func thumbnailSourceURLsAreWebOnlyWithoutCredentials() {
    func source(_ raw: String) -> String? { TodayWidgetSnapshot.thumbnailSourceURL(raw)?.absoluteString }
    #expect(source(" https://user:pw@img.example/a.jpg?s=1 ") == "https://img.example/a.jpg?s=1")
    #expect(source("https://img.example:443/a.jpg") == "https://img.example:443/a.jpg")
    #expect(source("https://img.example:8443/a.jpg") == nil)  // r3 B6: default ports only
    #expect(source("http://me@img.example/a.png") == "http://img.example/a.png")
    #expect(source("https://img.example/a.png") == "https://img.example/a.png")
    #expect(source("data:image/png;base64,AA") == nil)
    #expect(source("file:///etc/passwd") == nil)
    #expect(source("javascript:alert(1)") == nil)
  }

  /// Only the hero and the first `cardLimit` cards with a usable image need a thumbnail (PQ2),
  /// each URL once; the snapshot and the downloads come from the same selection (r3 B8).
  @Test func thumbnailSourcesAreTheHeroAndTheKeptCardsOnly() {
    let cards = (1...6).map {
      TodayCard(itemID: "i\($0)", feedID: "f1", imageURL: $0 == 3 ? "javascript:x" : "https://img.example/\($0).jpg",
                date: now.addingTimeInterval(-Double($0) * 60))
    }
    let layout = TodayLayout(generatedAt: now, hero: cards[0], sections: [TodaySection(kind: .unfiled, cards: Array(cards.dropFirst()))])
    let selection = TodayWidgetSelection(layout: layout, cardLimit: 3)
    #expect(selection.cards.map(\.itemID) == ["i2", "i3", "i4"])
    #expect(selection.thumbnailURLs.map(\.absoluteString) == ["https://img.example/1.jpg", "https://img.example/2.jpg", "https://img.example/4.jpg"])
    let names = Dictionary(uniqueKeysWithValues: selection.thumbnailURLs.map { ($0, $0.lastPathComponent) })
    let snapshot = selection.snapshot(thumbnails: names)
    #expect(([snapshot.hero!] + snapshot.cards).map(\.thumbnailFileName) == ["1.jpg", "2.jpg", nil, "4.jpg"])
  }

  /// r2 O1: a layout without a hero keeps its first card (no unconditional dropFirst).
  @Test func aLayoutWithoutAHeroKeepsItsFirstCard() {
    let layout = TodayLayout(
      generatedAt: now, hero: nil,
      sections: [TodaySection(kind: .unfiled, cards: [card("a", minutesAgo: 1), card("b", minutesAgo: 2)])])
    let snapshot = TodayWidgetSelection(layout: layout, cardLimit: 5).snapshot()
    #expect(snapshot.hero == nil)
    #expect(snapshot.cards.map(\.itemID) == ["a", "b"])
  }

  /// r2 B1: content equality is the whole snapshot except `generatedAt`, field by field.
  @Test func sameContentIsEverythingButGeneratedAt() {
    let base = TodayWidgetSnapshot(
      generatedAt: now,
      hero: TodayWidgetCard(itemID: "h", feedID: "f", title: "H", source: "S", thumbnailFileName: "h.jpg", date: now),
      cards: [TodayWidgetCard(itemID: "c", feedID: "f", title: "C", date: now)],
      emptyState: nil)
    var later = base
    later.generatedAt = now.addingTimeInterval(3600)
    #expect(base.hasSameContent(as: later))

    var variants: [String: TodayWidgetSnapshot] = [:]
    var v = base; v.version = 2; variants["version"] = v
    v = base; v.hero?.title = "H2"; variants["hero.title"] = v
    v = base; v.hero?.thumbnailFileName = nil; variants["hero.thumbnailFileName"] = v
    v = base; v.hero = nil; variants["hero"] = v
    v = base; v.cards[0].source = "S2"; variants["cards[0].source"] = v
    v = base; v.cards = []; variants["cards"] = v
    v = base; v.emptyState = .allCaughtUp; variants["emptyState"] = v
    for (field, variant) in variants {
      #expect(!base.hasSameContent(as: variant), "\(field)")
      #expect(!variant.hasSameContent(as: base), "\(field)")
    }
  }

  /// r2 B1 (reviewer Q8): a change only in the hero reloads.
  @Test func aHeroOnlyChangeReloads() async throws {
    var hero = TodayItem(id: "a", feedID: "f1", title: "A", published: now.addingTimeInterval(-60), firstSeenAt: now.addingTimeInterval(-60))
    let other = TodayItem(id: "b", feedID: "f1", title: "B", published: now.addingTimeInterval(-120), firstSeenAt: now.addingTimeInterval(-120))
    let library = MutableTodayLibrary([hero, other])
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(
      library: library, store: InMemoryWidgetSnapshotStore(), reloader: reloader, clock: FixedTodayClock(now), calendar: calendar("UTC"))
    let first = try await bridge.update()
    hero.title = "A, edited"
    library.set([hero, other])
    let second = try await bridge.update()
    #expect(first.cards == second.cards && first.hero != second.hero)
    #expect(reloader.reloadedKinds.count == 2)
  }

  /// r2 B1 (reviewer Q9): a change only in the empty state (noItems → allCaughtUp) reloads.
  @Test func anEmptyStateOnlyChangeReloads() async throws {
    let library = MutableTodayLibrary([])
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(
      library: library, store: InMemoryWidgetSnapshotStore(), reloader: reloader, clock: FixedTodayClock(now), calendar: calendar("UTC"))
    let first = try await bridge.update()
    var read = TodayItem(id: "r", feedID: "f1", published: now.addingTimeInterval(-60), firstSeenAt: now.addingTimeInterval(-60))
    read.isUnread = false
    library.set([read])
    let second = try await bridge.update()
    #expect(first.emptyState == .noItems && second.emptyState == .allCaughtUp)
    #expect(reloader.reloadedKinds.count == 2)
  }
}
