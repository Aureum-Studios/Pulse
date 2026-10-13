import Foundation
import Testing
@testable import TodayComposer

// Fixed clock: 2026-10-12 15:00 UTC, composed in UTC so day buckets are deterministic.
private let now = Date(timeIntervalSince1970: 1_791_817_200)
private let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

private func composer() -> TodayComposer {
  TodayComposer(clock: FixedTodayClock(now), calendar: utc)
}

private func item(
  _ id: String, feed: String = "f1", hoursAgo: Double, image: String? = nil,
  unread: Bool = true, published: Bool = true
) -> TodayItem {
  let date = now.addingTimeInterval(-hoursAgo * 3600)
  return TodayItem(
    id: id, feedID: feed, title: "T-\(id)",
    published: published ? date : nil, firstSeenAt: date,
    imageURL: image, isUnread: unread
  )
}

private let feeds = [
  TodayFeed(id: "f1", title: "Feed One", folderID: "news"),
  TodayFeed(id: "f2", title: "Feed Two", folderID: "tech"),
  TodayFeed(id: "f3", title: "Loose", folderID: nil),
]
private let folders = [TodayFolder(id: "tech", name: "Tech"), TodayFolder(id: "news", name: "News")]

struct TodayComposerTests {
  @Test func noFeedsGivesNoFeedsEmptyState() {
    let layout = composer().compose(TodayLibrarySnapshot(), settings: TodaySettings())
    #expect(layout.hero == nil)
    #expect(layout.sections.isEmpty)
    #expect(layout.emptyState == .noFeeds)
    #expect(layout.generatedAt == now)
  }

  @Test func feedsWithoutItemsGivesNoItems() {
    let layout = composer().compose(TodayLibrarySnapshot(feeds: feeds), settings: TodaySettings())
    #expect(layout.emptyState == .noItems)
  }

  @Test func allReadGivesAllCaughtUp() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 1, unread: false)])
    let layout = composer().compose(snap, settings: TodaySettings())
    #expect(layout.emptyState == .allCaughtUp)
    #expect(layout.hero == nil)
  }

  @Test func singleItemBecomesHeroWithNoSections() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 2)])
    let layout = composer().compose(snap, settings: TodaySettings())
    #expect(layout.hero?.itemID == "a")
    #expect(layout.hero?.style == .hero)
    #expect(layout.hero?.feedTitle == "Feed One")
    #expect(layout.sections.isEmpty)
    #expect(layout.emptyState == nil)
  }

  @Test func heroPrefersNewestItemWithImage() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [
      item("new", hoursAgo: 0.1), item("pic", hoursAgo: 3, image: "https://x/i.jpg"),
    ])
    let layout = composer().compose(snap, settings: TodaySettings())
    #expect(layout.hero?.itemID == "pic")
    #expect(layout.allCards.map(\.itemID) == ["pic", "new"])
  }

  @Test func heroFallsBackToNewestWhenNoImages() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("old", hoursAgo: 5), item("new", hoursAgo: 1)])
    #expect(composer().compose(snap, settings: TodaySettings()).hero?.itemID == "new")
  }

  @Test func timeSectioningBucketsByRecency() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [
      item("hero", hoursAgo: 0.1, image: "i"),
      item("h", hoursAgo: 0.5), item("t", hoursAgo: 5), item("y", hoursAgo: 20), item("o", hoursAgo: 40),
    ])
    let layout = composer().compose(snap, settings: TodaySettings(sectioning: .time))
    #expect(layout.sections.map(\.kind) == [
      .time(.lastHour), .time(.earlierToday), .time(.yesterday), .time(.older),
    ])
    #expect(layout.sections.map { $0.cards.map(\.itemID) } == [["h"], ["t"], ["y"], ["o"]])
  }

  @Test func windowExcludesOldItems() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 1), item("ancient", hoursAgo: 24 * 10)])
    let layout = composer().compose(snap, settings: TodaySettings(window: 48 * 3600))
    #expect(layout.allCards.map(\.itemID) == ["a"])
  }

  @Test func futureDatedItemsClampToFirstSeen() {
    let future = TodayItem(id: "fut", feedID: "f1", published: now.addingTimeInterval(86_400),
                           firstSeenAt: now.addingTimeInterval(-7200))
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 1), future])
    let layout = composer().compose(snap, settings: TodaySettings())
    #expect(layout.allCards.map(\.itemID) == ["a", "fut"])
    #expect(layout.allCards.last?.date == now.addingTimeInterval(-7200))
  }

  @Test func undatedItemsUseFirstSeen() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("u", hoursAgo: 3, published: false)])
    #expect(composer().compose(snap, settings: TodaySettings()).hero?.date == now.addingTimeInterval(-3 * 3600))
  }

  @Test func folderSectioningOrdersByNameWithUnfiledLast() {
    let snap = TodayLibrarySnapshot(feeds: feeds, folders: folders, items: [
      item("hero", hoursAgo: 0.1, image: "i"),
      item("a", feed: "f2", hoursAgo: 1), item("b", feed: "f3", hoursAgo: 2), item("c", feed: "f1", hoursAgo: 3),
    ])
    let layout = composer().compose(snap, settings: TodaySettings(sectioning: .folder))
    #expect(layout.sections.map(\.kind) == [
      .folder(id: "news", name: "News"), .folder(id: "tech", name: "Tech"), .unfiled,
    ])
    #expect(layout.sections.map { $0.cards.map(\.itemID) } == [["c"], ["a"], ["b"]])
  }

  @Test func bothSectioningSplitsTimeBucketsByFolder() {
    let snap = TodayLibrarySnapshot(feeds: feeds, folders: folders, items: [
      item("hero", hoursAgo: 0.1, image: "i"),
      item("a", feed: "f2", hoursAgo: 0.5), item("b", feed: "f1", hoursAgo: 0.6), item("c", feed: "f1", hoursAgo: 20),
    ])
    let layout = composer().compose(snap, settings: TodaySettings(sectioning: .both))
    #expect(layout.sections.map(\.kind) == [
      .timeAndFolder(.lastHour, .folder(id: "news", name: "News")),
      .timeAndFolder(.lastHour, .folder(id: "tech", name: "Tech")),
      .timeAndFolder(.yesterday, .folder(id: "news", name: "News")),
    ])
  }

  @Test func maxCardsPerSectionCapsAndReportsOverflow() {
    let items = (1...5).map { item("i\($0)", hoursAgo: Double($0)) }
    let snap = TodayLibrarySnapshot(feeds: feeds, items: items)
    let layout = composer().compose(snap, settings: TodaySettings(maxCardsPerSection: 2))
    let section = try! #require(layout.sections.first)
    #expect(section.cards.count == 2)
    #expect(section.hiddenCount == 2)
  }

  @Test func readItemsExcludedHiddenIncludedWhenAsked() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 1), item("r", hoursAgo: 2, unread: false)])
    #expect(composer().compose(snap, settings: TodaySettings()).allCards.count == 1)
    #expect(composer().compose(snap, settings: TodaySettings(includeRead: true)).allCards.count == 2)
  }

  @Test func deterministicTieBreakById() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("b", hoursAgo: 1), item("a", hoursAgo: 1)])
    #expect(composer().compose(snap, settings: TodaySettings()).allCards.map(\.itemID) == ["a", "b"])
  }

  @Test func clockIsInjected() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("a", hoursAgo: 0.5)])
    let later = TodayComposer(clock: FixedTodayClock(now.addingTimeInterval(86_400)), calendar: utc)
    let layout = later.compose(snap, settings: TodaySettings())
    #expect(layout.generatedAt == now.addingTimeInterval(86_400))
    // Same pure function, explicit `now`:
    #expect(TodayComposer.compose(snap, settings: TodaySettings(), now: now, calendar: utc) == composer().compose(snap, settings: TodaySettings()))
  }

  @Test func itemsWithUnknownFeedAreSkipped() {
    let snap = TodayLibrarySnapshot(feeds: feeds, items: [item("x", feed: "gone", hoursAgo: 1)])
    #expect(composer().compose(snap, settings: TodaySettings()).emptyState == .noItems)
  }
}
