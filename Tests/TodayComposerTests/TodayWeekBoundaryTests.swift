import Foundation
import Testing
@testable import TodayComposer

// AUR-30 r2: pins the `.thisWeek` boundary (year end, month end, same week number in another
// year, DST, non-UTC timezone, ISO minimumDaysInFirstWeek) and future-dated items.

private func cal(_ tz: String, firstWeekday: Int, minDays: Int? = nil) -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: tz)!
  c.firstWeekday = firstWeekday
  if let minDays { c.minimumDaysInFirstWeek = minDays }
  return c
}

private func d(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

struct WeekBoundaryCase: Sendable, CustomTestStringConvertible {
  var name: String
  var now: String
  var tz: String = "UTC"
  var firstWeekday: Int = 2  // Monday
  var minDays: Int? = nil
  var item: String
  var expected: TodayTimeBucket
  var testDescription: String { name }
}

private let cases: [WeekBoundaryCase] = [
  // (a) Week spanning the year end, Monday-first: week is Mon 2026-12-28 … Sun 2027-01-03.
  .init(name: "year end: Tue Dec 29 is this week", now: "2027-01-02T15:00:00Z", item: "2026-12-29T10:00:00Z", expected: .thisWeek),
  .init(name: "year end: Mon Dec 28 is this week", now: "2027-01-02T15:00:00Z", item: "2026-12-28T00:00:00Z", expected: .thisWeek),
  .init(name: "year end: Sun Dec 27 is older", now: "2027-01-02T15:00:00Z", item: "2026-12-27T23:59:59Z", expected: .older),
  .init(name: "year end ISO (minDays 4): Mon Dec 28 is this week", now: "2027-01-01T15:00:00Z", minDays: 4, item: "2026-12-28T10:00:00Z", expected: .thisWeek),
  // (b) Week spanning a month boundary: week is Mon 2026-09-28 … Sun 2026-10-04.
  .init(name: "month end: Tue Sep 29 is this week", now: "2026-10-03T15:00:00Z", item: "2026-09-29T10:00:00Z", expected: .thisWeek),
  .init(name: "month end: Sun Sep 27 is older", now: "2026-10-03T15:00:00Z", item: "2026-09-27T10:00:00Z", expected: .older),
  // (c) Same week number one year earlier.
  .init(name: "same week number last year is older", now: "2026-10-15T15:00:00Z", item: "2025-10-14T15:00:00Z", expected: .older),
  .init(name: "same year-end week number last year is older", now: "2027-01-02T15:00:00Z", item: "2025-12-30T10:00:00Z", expected: .older),
  // (d) DST: US fall-back Sun 2026-11-01; Sunday-first New York week starts Sun Nov 1 00:00 EDT.
  .init(name: "DST: Sun Nov 1 00:30 EDT is this week", now: "2026-11-04T17:00:00Z", tz: "America/New_York", firstWeekday: 1, item: "2026-11-01T04:30:00Z", expected: .thisWeek),
  .init(name: "DST: Sat Oct 31 23:30 EDT is older", now: "2026-11-04T17:00:00Z", tz: "America/New_York", firstWeekday: 1, item: "2026-11-01T03:30:00Z", expected: .older),
  // (d) Non-UTC timezone: the same instant is Mon 05:00 in Tokyo but Sun 13:00 in Los Angeles.
  .init(name: "Tokyo: Mon 05:00 JST is this week", now: "2026-10-15T15:00:00Z", tz: "Asia/Tokyo", item: "2026-10-11T20:00:00Z", expected: .thisWeek),
  .init(name: "Los Angeles: Sun 13:00 PDT is older", now: "2026-10-15T15:00:00Z", tz: "America/Los_Angeles", item: "2026-10-11T20:00:00Z", expected: .older),
  // Today and yesterday take precedence over this week.
  .init(name: "Mon-first Monday: Sunday is yesterday", now: "2026-10-12T15:00:00Z", item: "2026-10-11T12:00:00Z", expected: .yesterday),
  .init(name: "Sun-first Sunday: Saturday is yesterday", now: "2026-10-18T15:00:00Z", firstWeekday: 1, item: "2026-10-17T12:00:00Z", expected: .yesterday),
  // Future-dated items are pinned to Latest.
  .init(name: "future-dated item is lastHour", now: "2026-10-15T15:00:00Z", item: "2026-10-17T15:00:00Z", expected: .lastHour),
]

struct TodayWeekBoundaryTests {
  @Test(arguments: cases)
  func bucket(_ c: WeekBoundaryCase) {
    let bucketer = TodayTimeBucketer(now: d(c.now), calendar: cal(c.tz, firstWeekday: c.firstWeekday, minDays: c.minDays))
    #expect(bucketer.bucket(for: d(c.item)) == c.expected)
  }

  @Test func futureDatedItemComposesIntoLatestSection() {
    let now = d("2026-10-15T15:00:00Z")
    let hero = TodayItem(id: "hero", feedID: "f1", published: now, firstSeenAt: now, imageURL: "https://x.test/i.jpg")
    let future = d("2026-10-16T15:00:00Z")  // e.g. clock skew on firstSeenAt
    let skewed = TodayItem(id: "future", feedID: "f1", published: future, firstSeenAt: future)
    let layout = TodayComposer.compose(
      TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: [hero, skewed]),
      settings: TodaySettings(sectioning: .time), now: now, calendar: cal("UTC", firstWeekday: 2))
    #expect(layout.sections.map(\.kind) == [.time(.lastHour)])
    #expect(layout.sections.first?.cards.map(\.itemID) == ["future"])
  }
}
