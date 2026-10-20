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

private func ids(_ s: TodayWidgetSnapshot) -> [String] {
  [s.hero?.itemID].compactMap { $0 } + s.cards.map(\.itemID)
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
    let snapshot = TodayWidgetSnapshot(layout: layout, cardLimit: 5)
    #expect(ids(snapshot) == ["h", "x", "y"])
    #expect(ids(snapshot) == layout.orderedItemIDs)
  }

  /// Kills "hero not dropped / hero dropped twice" (r1 M12): cards start right after the hero.
  @Test func cardsStartRightAfterTheHero() {
    let layout = TodayLayout(
      generatedAt: now, hero: card("h", minutesAgo: 1, style: .hero),
      sections: [TodaySection(kind: .unfiled, cards: [card("a", minutesAgo: 2), card("b", minutesAgo: 3)])])
    let snapshot = TodayWidgetSnapshot(layout: layout, cardLimit: 1)
    #expect(snapshot.hero?.itemID == "h")
    #expect(snapshot.cards.map(\.itemID) == ["a"])
  }

  @Test func emptyLayoutHasNoHeroOrCards() {
    let snapshot = TodayWidgetSnapshot(layout: TodayLayout(generatedAt: now, hero: nil, sections: [], emptyState: .noItems))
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
      ids(try await TodayWidgetBridge(
        library: library, store: InMemoryWidgetSnapshotStore(), reloader: SpyTimelineReloader(),
        clock: FixedTodayClock(now), calendar: calendar(zone)
      ).update())
    }
    #expect(try await order("UTC") == ["hero", "a12", "z13"])  // same bucket: Alpha before Zeta
    #expect(try await order("Etc/GMT-11") == ["hero", "z13", "a12"])  // today before yesterday
  }

  /// Credentials never reach the shared file (r1 O7); the rest of the URL is kept.
  @Test func imageURLCredentialsAreStripped() {
    let withCredentials = TodayWidgetCard(card: TodayCard(
      itemID: "x", feedID: "f1", imageURL: " https://user:pw@img.example:8443/a.jpg?s=1 ", date: now))
    #expect(withCredentials.imageURL == "https://img.example:8443/a.jpg?s=1")
    let userOnly = TodayWidgetCard(card: TodayCard(itemID: "x", feedID: "f1", imageURL: "http://me@img.example/a.png", date: now))
    #expect(userOnly.imageURL == "http://img.example/a.png")
    let plain = TodayWidgetCard(card: TodayCard(itemID: "x", feedID: "f1", imageURL: "https://img.example/a.png", date: now))
    #expect(plain.imageURL == "https://img.example/a.png")
    let unusable = TodayWidgetCard(card: TodayCard(itemID: "x", feedID: "f1", imageURL: "data:image/png;base64,AA", date: now))
    #expect(unusable.imageURL == nil)
  }
}
