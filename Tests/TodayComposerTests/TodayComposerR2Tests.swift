import Foundation
import Testing
@testable import TodayComposer

// AUR-28 r2: effective-date parity with ReadState, boundaries, DST, folder ordering, hero fallback.

private let feeds = [TodayFeed(id: "f1", title: "One", folderID: nil)]

private func calendar(_ tz: String) -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: tz)!
  return c
}

private func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

private func at(_ date: Date, _ id: String = "x", feed: String = "f1") -> TodayItem {
  TodayItem(id: id, feedID: feed, published: date, firstSeenAt: date)
}

/// Composes with a hero-absorbing item so every other item lands in a section.
private func sectionKinds(
  _ items: [TodayItem], now: Date, tz: String = "UTC", settings: TodaySettings = TodaySettings()
) -> [String: TodaySectionKind] {
  let hero = TodayItem(id: "hero", feedID: "f1", published: now, firstSeenAt: now, imageURL: "i")
  let layout = TodayComposer.compose(
    TodayLibrarySnapshot(feeds: feeds, items: items + [hero]), settings: settings, now: now, calendar: calendar(tz))
  var out: [String: TodaySectionKind] = [:]
  for s in layout.sections { for c in s.cards { out[c.itemID] = s.kind } }
  return out
}

struct TodayComposerR2Tests {
  // MARK: Effective date == ReadState.coverageDate

  @Test func effectiveDateUsesUpdatedAtWhenPublishedMissing() {
    let seen = iso("2026-10-12T14:00:00Z")
    let updated = iso("2026-10-12T10:00:00Z")
    let item = TodayItem(id: "u", feedID: "f1", updatedAt: updated, firstSeenAt: seen)
    #expect(item.effectiveDate == updated)
  }

  @Test func effectiveDatePrefersPublishedAndClampsToFirstSeen() {
    let seen = iso("2026-10-12T14:00:00Z")
    #expect(TodayItem(id: "p", feedID: "f1", published: iso("2026-10-12T09:00:00Z"),
                      updatedAt: iso("2026-10-12T11:00:00Z"), firstSeenAt: seen).effectiveDate
            == iso("2026-10-12T09:00:00Z"))
    #expect(TodayItem(id: "f", feedID: "f1", updatedAt: iso("2026-10-13T00:00:00Z"), firstSeenAt: seen).effectiveDate == seen)
    #expect(TodayItem(id: "n", feedID: "f1", firstSeenAt: seen).effectiveDate == seen)
  }

  // MARK: Boundaries

  @Test func exactlyOneHourIsEarlierTodayJustUnderIsLastHour() {
    let now = iso("2026-10-12T15:00:00Z")
    let kinds = sectionKinds([at(now - 3600, "edge"), at(now - 3599, "under")], now: now)
    #expect(kinds["edge"] == .time(.earlierToday))
    #expect(kinds["under"] == .time(.lastHour))
  }

  @Test func exactlyWindowIsIncludedOneSecondMoreIsNot() {
    let now = iso("2026-10-12T15:00:00Z")
    let w = TodaySettings.defaultWindow
    let kinds = sectionKinds([at(now - w, "edge"), at(now - w - 1, "out")], now: now)
    #expect(kinds["edge"] != nil)
    #expect(kinds["out"] == nil)
  }

  // MARK: DST (America/New_York)

  @Test func fallBackDayIs25HoursButStillYesterday() {
    // Nov 1 2026: clocks fall back. now = Nov 2 00:30 EST.
    let now = iso("2026-11-02T05:30:00Z")
    let kinds = sectionKinds([
      at(iso("2026-11-01T04:30:00Z"), "y"),   // Nov 1 00:30 EDT, 25h earlier
      at(iso("2026-11-01T03:59:00Z"), "o"),   // Oct 31 23:59 EDT
    ], now: now, tz: "America/New_York")
    #expect(kinds["y"] == .time(.yesterday))
    #expect(kinds["o"] == .time(.older))
  }

  @Test func springForwardDayIs23HoursAndStillYesterday() {
    // Mar 8 2026: clocks spring forward. now = Mar 9 00:30 EDT.
    let now = iso("2026-03-09T04:30:00Z")
    let kinds = sectionKinds([
      at(iso("2026-03-08T05:30:00Z"), "y"),   // Mar 8 00:30 EST, 23h earlier
      at(iso("2026-03-08T04:59:00Z"), "o"),   // Mar 7 23:59 EST
    ], now: now, tz: "America/New_York")
    #expect(kinds["y"] == .time(.yesterday))
    #expect(kinds["o"] == .time(.older))
  }

  // MARK: Folder ordering

  @Test func folderNameKeyNormalisesCaseAndWhitespace() {
    #expect(TodayFolderNameKey.key("  Tech \u{00A0}  NEWS\u{200B}") == "tech news")
    #expect(TodayFolderNameKey.key("\u{FEFF}Café") == "café")
  }

  @Test func foldersSortByNormalisedLocalizedNameThenID() {
    let folders = [
      TodayFolder(id: "z", name: "  Zeta"), TodayFolder(id: "b", name: "beta"),
      TodayFolder(id: "a2", name: "ALPHA"), TodayFolder(id: "a1", name: "alpha "),
      TodayFolder(id: "n10", name: "Item 10"), TodayFolder(id: "n2", name: "Item 2"),
    ]
    let fs = folders.map { TodayFeed(id: "feed-\($0.id)", folderID: $0.id) }
    let now = iso("2026-10-12T15:00:00Z")
    let items = folders.enumerated().map { i, f in at(now - Double(i + 1) * 60, "i-\(f.id)", feed: "feed-\(f.id)") }
    let hero = TodayItem(id: "hero", feedID: fs[0].id, published: now, firstSeenAt: now, imageURL: "i")
    let layout = TodayComposer.compose(
      TodayLibrarySnapshot(feeds: fs, folders: folders, items: items + [hero]),
      settings: TodaySettings(sectioning: .folder), now: now, calendar: calendar("UTC"))
    #expect(layout.sections.map(\.id) == ["folder:a1", "folder:a2", "folder:b", "folder:n2", "folder:n10", "folder:z"])
  }

  @Test func timeBucketsAreComparableInDisplayOrder() {
    #expect(TodayTimeBucket.allCases.sorted() == [.lastHour, .earlierToday, .yesterday, .thisWeek, .older])
  }

  // MARK: Hero

  @Test func heroFallsBackToNewestWhenNoItemHasAnImage() {
    let now = iso("2026-10-12T15:00:00Z")
    let items = [at(now - 600, "older"), at(now - 60, "newest"), TodayItem(id: "empty", feedID: "f1",
                 published: now - 30, firstSeenAt: now - 30, imageURL: "")]
    let layout = TodayComposer.compose(TodayLibrarySnapshot(feeds: feeds, items: items),
                                       settings: TodaySettings(), now: now, calendar: calendar("UTC"))
    #expect(layout.hero?.itemID == "empty")  // empty imageURL counts as no image → newest overall
    #expect(layout.hero?.style == .hero)
  }

  // MARK: Public inits

  @Test func outputModelIsPubliclyConstructible() {
    let card = TodayCard(itemID: "a", feedID: "f", date: .distantPast)
    let layout = TodayLayout(generatedAt: .distantPast, hero: card,
                             sections: [TodaySection(kind: .unfiled, cards: [card])])
    #expect(layout.sections.first?.hiddenCount == 0)
    #expect(layout.emptyState == nil)
    #expect(card.style == .standard && card.isUnread)
  }
}

// AUR-28 r3: invalid windows fall back to the default window; cap of 0.
struct TodayComposerR3Tests {
  private let now = ISO8601DateFormatter().date(from: "2026-10-12T15:00:00Z")!

  private func ids(window: TimeInterval) -> Set<String> {
    let feeds = [TodayFeed(id: "f1")]
    let items = [71.0, 73.0].map { h in
      TodayItem(id: "\(Int(h))h", feedID: "f1", published: now - h * 3600, firstSeenAt: now - h * 3600)
    }
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let layout = TodayComposer.compose(TodayLibrarySnapshot(feeds: feeds, items: items),
                                       settings: TodaySettings(window: window), now: now, calendar: utc)
    return Set(layout.allCards.map(\.itemID))
  }

  @Test func zeroWindowFallsBackToDefault() { #expect(ids(window: 0) == ["71h"]) }
  @Test func negativeWindowFallsBackToDefault() { #expect(ids(window: -3600) == ["71h"]) }
  @Test(arguments: [TimeInterval.nan, .infinity, -.infinity])
  func nonFiniteWindowFallsBackToDefault(_ w: TimeInterval) { #expect(ids(window: w) == ["71h"]) }
  @Test func validWindowIsUsedAsIs() { #expect(ids(window: 80 * 3600) == ["71h", "73h"]) }

  @Test func zeroCapShowsNoCardsButReportsHiddenCount() {
    let feeds = [TodayFeed(id: "f1")]
    let items = (1...3).map { TodayItem(id: "i\($0)", feedID: "f1", published: now - Double($0) * 60, firstSeenAt: now - Double($0) * 60) }
    let layout = TodayComposer.compose(TodayLibrarySnapshot(feeds: feeds, items: items),
                                       settings: TodaySettings(maxCardsPerSection: 0), now: now, calendar: .current)
    #expect(layout.hero?.itemID == "i1")
    #expect(layout.sections.map(\.cards.count) == [0])
    #expect(layout.sections.map(\.hiddenCount) == [2])
  }
}
