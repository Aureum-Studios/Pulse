import Foundation
import Testing
@testable import TodayComposer

// AUR-29: recency ordering, image hero + text fallback, per-feed caps, card meta.
private let now = Date(timeIntervalSince1970: 1_791_817_200)  // 2026-10-12 15:00 UTC
private let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

private func at(_ hoursAgo: Double) -> Date { now.addingTimeInterval(-hoursAgo * 3600) }

private func item(_ id: String, feed: String = "a", hoursAgo: Double, image: String? = nil) -> TodayItem {
  TodayItem(id: id, feedID: feed, title: id, published: at(hoursAgo), firstSeenAt: now, imageURL: image)
}

private let feeds = [TodayFeed(id: "a", title: "Alpha"), TodayFeed(id: "b", title: "Beta")]

private func compose(_ items: [TodayItem], perFeed: Int? = nil, sectionCap: Int? = nil) -> TodayLayout {
  TodayComposer(clock: FixedTodayClock(now), calendar: utc).compose(
    TodayLibrarySnapshot(feeds: feeds, items: items),
    settings: TodaySettings(maxCardsPerSection: sectionCap, maxCardsPerFeedPerSection: perFeed))
}

private func sectionIDs(_ layout: TodayLayout) -> [[String]] { layout.sections.map { $0.cards.map(\.itemID) } }

struct TodayRankingTests {
  // MARK: Ordering

  @Test func ordersByPublishedFallingBackToUpdatedNewestFirst() {
    let updatedOnly = TodayItem(id: "u", feedID: "a", updatedAt: at(2), firstSeenAt: now)
    let layout = compose([item("p3", hoursAgo: 3), updatedOnly, item("p1", hoursAgo: 1)])
    #expect(layout.allCards.map(\.itemID) == ["p1", "u", "p3"])
  }

  // MARK: Hero

  @Test func heroIgnoresUnusableImagesAndPicksNewestUsableOne() {
    let layout = compose([
      item("blank", hoursAgo: 0.1, image: "   "),
      item("junk", hoursAgo: 0.2, image: "not a url"),
      item("ok", hoursAgo: 0.3, image: "https://x.test/i.jpg"),
    ])
    #expect(layout.hero?.itemID == "ok")
    #expect(layout.hero?.isTextOnly == false)
  }

  @Test func textForwardHeroOnNewestWhenNoUsableImage() {
    let layout = compose([item("old", hoursAgo: 2, image: "ftp://x/i.jpg"), item("new", hoursAgo: 1, image: " ")])
    #expect(layout.hero?.itemID == "new")
    #expect(layout.hero?.style == .hero)
    #expect(layout.hero?.isTextOnly == true)
  }

  // MARK: Per-feed caps

  @Test func perFeedCapOverflowsToNextSectionInsteadOfHiding() {
    // lastHour: a1,a2,a3,b1 ; earlierToday: a4. Hero = a0 (newest).
    let items = [
      item("a0", hoursAgo: 0.05), item("a1", hoursAgo: 0.1), item("a2", hoursAgo: 0.2),
      item("a3", hoursAgo: 0.3), item("b1", feed: "b", hoursAgo: 0.4), item("a4", hoursAgo: 3),
    ]
    let layout = compose(items, perFeed: 2)
    #expect(sectionIDs(layout) == [["a1", "a2", "b1"], ["a3", "a4"]])
    #expect(layout.sections.map(\.hiddenCount) == [0, 0])
  }

  @Test func overflowCascadesAcrossSectionsAndLastSectionKeepsEverything() {
    let items = [
      item("h", feed: "b", hoursAgo: 0), item("a1", hoursAgo: 0.1), item("a2", hoursAgo: 0.2),
      item("a3", hoursAgo: 0.3), item("y1", hoursAgo: 30),
    ]
    let layout = compose(items, perFeed: 1)
    // lastHour keeps a1; a2,a3 overflow to yesterday (the only later section), which keeps all.
    #expect(sectionIDs(layout) == [["a1"], ["a2", "a3", "y1"]])
    #expect(Set(layout.allCards.map(\.itemID)) == Set(items.map(\.id)))
  }

  @Test func noPerFeedCapByDefault() {
    let items = [item("a0", hoursAgo: 0), item("a1", hoursAgo: 0.1), item("a2", hoursAgo: 0.2)]
    #expect(sectionIDs(compose(items)) == [["a1", "a2"]])
  }

  @Test func perFeedCapBelowOneIsTreatedAsOne() {
    let items = [item("a0", hoursAgo: 0), item("a1", hoursAgo: 0.1), item("a2", hoursAgo: 3)]
    #expect(sectionIDs(compose(items, perFeed: 0)) == [["a1"], ["a2"]])
  }

  // MARK: Card meta

  @Test func cardsCarrySourceNameAndRelativeTime() throws {
    let layout = compose([item("x", hoursAgo: 0), item("y", feed: "b", hoursAgo: 2)])
    let card = try #require(layout.sections.first?.cards.first)
    #expect(card.sourceName == "Beta")
    #expect(card.age(at: now) == .hours(2))
  }

  @Test func ageIsFlooredIntoCoarseUnits() {
    func age(_ seconds: TimeInterval) -> TodayCardAge {
      TodayCard(itemID: "i", feedID: "f", date: now.addingTimeInterval(-seconds)).age(at: now)
    }
    #expect(age(-600) == .justNow)  // future-dated
    #expect(age(59) == .justNow)
    #expect(age(60) == .minutes(1))
    #expect(age(3599) == .minutes(59))
    #expect(age(3600) == .hours(1))
    #expect(age(86399) == .hours(23))
    #expect(age(3 * 86400 + 5) == .days(3))
  }

  @Test func sourceNameFallsBackWhenFeedHasNoTitle() {
    let card = TodayCard(itemID: "i", feedID: "f", feedTitle: "  ", date: now)
    #expect(card.sourceName == nil)
  }
}
