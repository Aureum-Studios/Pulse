import Foundation
import Testing
@testable import TodayComposer

// AUR-30: section-mode fixtures (time buckets incl. This Week, folder, both) + unread-only filter.

// Fixture clock: Thursday 2026-10-15 15:00 UTC. Week (firstWeekday = Monday) starts Mon Oct 12.
private let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00Z")!

private func calendar(firstWeekday: Int = 2) -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  c.firstWeekday = firstWeekday
  return c
}

private func item(_ id: String, feed: String = "f1", hoursAgo: Double, unread: Bool = true, image: String? = nil) -> TodayItem {
  let d = now.addingTimeInterval(-hoursAgo * 3600)
  return TodayItem(id: id, feedID: feed, published: d, firstSeenAt: d, imageURL: image, isUnread: unread)
}

private let feeds = [
  TodayFeed(id: "f1", folderID: "news"),
  TodayFeed(id: "f2", folderID: "tech"),
  TodayFeed(id: "f3", folderID: nil),
]
private let folders = [TodayFolder(id: "tech", name: "Tech"), TodayFolder(id: "news", name: "News")]

/// One item per time bucket, plus a hero-absorbing item; spread across folders.
private let fixtureItems = [
  item("hero", hoursAgo: 0, image: "i"),
  item("latest", feed: "f2", hoursAgo: 0.5),           // Thu 14:30 → lastHour
  item("today", feed: "f1", hoursAgo: 6),              // Thu 09:00 → earlierToday
  item("yday", feed: "f3", hoursAgo: 24),              // Wed 15:00 → yesterday
  item("week", feed: "f2", hoursAgo: 60),              // Tue 03:00 → thisWeek
  item("monday", feed: "f1", hoursAgo: 72),            // Mon 15:00 → thisWeek
  item("lastweek", feed: "f3", hoursAgo: 90),          // Sun Oct 11 21:00 → older
]
private let wideWindow = TodaySettings.defaultWindow * 3

private func compose(_ items: [TodayItem], _ settings: TodaySettings, cal: Calendar = calendar()) -> TodayLayout {
  TodayComposer.compose(TodayLibrarySnapshot(feeds: feeds, folders: folders, items: items),
                        settings: settings, now: now, calendar: cal)
}

struct TodaySectionModeFixtureTests {
  @Test func timeModeHasLatestEarlierTodayYesterdayThisWeekOlder() {
    let layout = compose(fixtureItems, TodaySettings(sectioning: .time, window: wideWindow))
    #expect(layout.sections.map(\.kind) == [
      .time(.lastHour), .time(.earlierToday), .time(.yesterday), .time(.thisWeek), .time(.older),
    ])
    #expect(layout.sections.map { $0.cards.map(\.itemID) } == [["latest"], ["today"], ["yday"], ["week", "monday"], ["lastweek"]])
  }

  @Test func thisWeekRespectsCalendarFirstWeekday() {
    // Sunday-first week starts Sun Oct 11, so Sunday 21:00 is "this week".
    let layout = compose(fixtureItems, TodaySettings(sectioning: .time, window: wideWindow), cal: calendar(firstWeekday: 1))
    #expect(layout.sections.last?.kind == .time(.thisWeek))
    #expect(layout.sections.last?.cards.map(\.itemID) == ["week", "monday", "lastweek"])
  }

  @Test func folderModeGroupsByFolderUnfiledLast() {
    let layout = compose(fixtureItems, TodaySettings(sectioning: .folder, window: wideWindow))
    #expect(layout.sections.map(\.id) == ["folder:news", "folder:tech", "unfiled"])
    #expect(layout.sections.map { $0.cards.map(\.itemID) } == [["today", "monday"], ["latest", "week"], ["yday", "lastweek"]])
  }

  @Test func bothModeSplitsThisWeekByFolder() {
    let layout = compose(fixtureItems, TodaySettings(sectioning: .both, window: wideWindow))
    #expect(layout.sections.map(\.id) == [
      "time:lastHour/folder:tech", "time:earlierToday/folder:news", "time:yesterday/unfiled",
      "time:thisWeek/folder:news", "time:thisWeek/folder:tech", "time:older/unfiled",
    ])
  }

  @Test func unreadOnlyExcludesReadItemsInEveryMode() {
    let read: Set = ["today", "week", "lastweek"]
    let items = fixtureItems.map { var i = $0; i.isUnread = !read.contains(i.id); return i }
    for mode in TodaySectioning.allCases {
      let ids = Set(compose(items, TodaySettings(sectioning: mode, window: wideWindow)).allCards.map(\.itemID))
      #expect(ids.isDisjoint(with: read), "mode \(mode)")
      #expect(ids == ["hero", "latest", "yday", "monday"], "mode \(mode)")
      let all = Set(compose(items, TodaySettings(sectioning: mode, window: wideWindow, includeRead: true)).allCards.map(\.itemID))
      #expect(all.isSuperset(of: read), "mode \(mode)")
    }
  }

  @Test func identicalInputGivesIdenticalOutputRegardlessOfInputOrder() {
    for mode in TodaySectioning.allCases {
      let s = TodaySettings(sectioning: mode, window: wideWindow)
      let a = compose(fixtureItems, s)
      #expect(a == compose(fixtureItems, s))
      #expect(a == compose(fixtureItems.reversed(), s))
    }
  }
}
