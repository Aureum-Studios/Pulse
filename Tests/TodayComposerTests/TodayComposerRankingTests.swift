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

private let feeds = [
  TodayFeed(id: "a", title: "Alpha", folderID: "news"), TodayFeed(id: "b", title: "Beta", folderID: "tech"),
  TodayFeed(id: "c", title: "Gamma"), TodayFeed(id: "d", title: "Delta", folderID: "news"),
]
private let folders = [TodayFolder(id: "news", name: "News"), TodayFolder(id: "tech", name: "Tech")]

private func compose(
  _ items: [TodayItem], perFeed: Int? = nil, sectioning: TodaySectioning = .time
) -> TodayLayout {
  TodayComposer(clock: FixedTodayClock(now), calendar: utc).compose(
    TodayLibrarySnapshot(feeds: feeds, folders: folders, items: items),
    settings: TodaySettings(sectioning: sectioning, maxCardsPerFeedPerSection: perFeed.map { PerFeedCap($0)! }))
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

  @Test func bothModeOverflowStaysInsideItsFolderGroup() {
    // lastHour/News: a1,a2 · lastHour/Tech: b1 · yesterday/News: a3. Hero = h (unfiled).
    let items = [
      item("h", feed: "c", hoursAgo: 0), item("a1", hoursAgo: 0.1), item("a2", hoursAgo: 0.2),
      item("b1", feed: "b", hoursAgo: 0.3), item("a3", hoursAgo: 30),
    ]
    let layout = compose(items, perFeed: 1, sectioning: .both)
    #expect(layout.sections.map(\.id) == ["time:lastHour/folder:news", "time:lastHour/folder:tech", "time:yesterday/folder:news"])
    #expect(sectionIDs(layout) == [["a1"], ["b1"], ["a2", "a3"]])
  }

  @Test func folderModeOverflowStaysInItsOwnFolderNewestFirst() {
    // .folder: News a1(1h), a2(2h), d1(3h) · Tech b1(4h). a2 overflows but has no later News section.
    let items = [
      item("h", feed: "c", hoursAgo: 0), item("a1", hoursAgo: 1), item("a2", hoursAgo: 2),
      item("d1", feed: "d", hoursAgo: 3), item("b1", feed: "b", hoursAgo: 4),
    ]
    let layout = compose(items, perFeed: 1, sectioning: .folder)
    #expect(layout.sections.map(\.id) == ["folder:news", "folder:tech"])
    #expect(sectionIDs(layout) == [["a1", "a2", "d1"], ["b1"]])
    #expect(layout.sections.map(\.hiddenCount) == [0, 0])
  }

  // MARK: PerFeedCap validation

  @Test(arguments: [0, -1, Int.min]) func perFeedCapRejectsValuesBelowOne(_ raw: Int) {
    #expect(PerFeedCap(raw) == nil)
  }

  @Test(arguments: [1, 3, Int.max]) func perFeedCapKeepsPositiveValues(_ raw: Int) {
    #expect(PerFeedCap(raw)?.value == raw)
  }

  // MARK: Card meta

  @Test func imageURLWithoutHostIsTextOnly() {
    #expect(TodayCard(itemID: "i", feedID: "a", imageURL: "https:///i.jpg", date: now).isTextOnly)
  }

  @Test func whitespacePaddedValidImageURLIsUsable() {
    #expect(!TodayCard(itemID: "i", feedID: "a", imageURL: "  https://x.test/i.jpg\n", date: now).isTextOnly)
  }

  @Test func cardsCarrySourceName() throws {
    let layout = compose([item("x", hoursAgo: 0), item("y", feed: "b", hoursAgo: 2)])
    let card = try #require(layout.sections.first?.cards.first)
    #expect(card.sourceName == "Beta")
  }

  @Test func sourceNameFallsBackWhenFeedHasNoTitle() {
    let card = TodayCard(itemID: "i", feedID: "f", feedTitle: "  ", date: now)
    #expect(card.sourceName == nil)
  }
}
