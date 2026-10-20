import Foundation
import Testing
import TodayComposer

// AUR-32: primary TodayComposer suite. Named fixture libraries + one fixed `now`, asserting on
// the composed `TodayLayout` (structural snapshots and invariants), never on rendering. Uses the
// public API only.

// MARK: - Fixed clock

/// Thursday 2026-10-15 15:00 UTC. Monday-first week, so "this week" starts Mon Oct 12 00:00.
private let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00Z")!
private func gregorian(_ timeZone: String) -> Calendar {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: timeZone)!
  c.firstWeekday = 2
  return c
}
private let calendar = gregorian("UTC")
/// Six days back (cutoff Fri Oct 9 15:00), so every time bucket incl. `.older` has items.
private let window: TimeInterval = 6 * 24 * 3600

// MARK: - Fixture libraries

private enum Fixture {
  /// Display order is culture, news, tech (normalised, case-insensitive). A literal comparison of the
  /// raw names would give "News", "culture", "tech " instead.
  static let folders = [
    TodayFolder(id: "tech", name: "tech "),
    TodayFolder(id: "news", name: "News"),
    TodayFolder(id: "culture", name: "culture"),
  ]
  static let feeds = [
    TodayFeed(id: "wire", title: "The Wire", folderID: "news"),
    TodayFeed(id: "ledger", title: "Ledger", folderID: "news"),
    TodayFeed(id: "byte", title: "Byte", folderID: "tech"),
    TodayFeed(id: "atlas", title: "Atlas", folderID: "culture"),
    TodayFeed(id: "zine", title: "Zine", folderID: "culture"),
    TodayFeed(id: "loose", title: "Loose Notes"),  // unfiled
  ]

  static func item(
    _ id: String, _ feed: String, hoursAgo: Double, imageURL: String? = nil, unread: Bool = true
  ) -> TodayItem {
    let date = now.addingTimeInterval(-hoursAgo * 3600)
    return TodayItem(
      id: id, feedID: feed, title: "Title \(id)", published: date, firstSeenAt: date,
      imageURL: imageURL, isUnread: unread)
  }

  static func image(_ name: String) -> String { "https://img.test/\(name).jpg" }

  /// A realistic library: every bucket and folder populated, a same-instant tie, read items, a
  /// future-dated and an undated item, plus one out-of-window and one orphaned (unknown feed) item.
  static let magazineItems: [TodayItem] = [
    item("w0", "wire", hoursAgo: 0.1, imageURL: image("w0"), unread: false),  // newest image, but read
    item("w1", "wire", hoursAgo: 0.2),                                        // newest unread, text only
    item("b1", "byte", hoursAgo: 0.4, imageURL: image("b1")),                 // newest unread image → hero
    item("l1", "ledger", hoursAgo: 0.75),
    TodayItem(id: "fut", feedID: "ledger", published: now.addingTimeInterval(86_400),
              firstSeenAt: now.addingTimeInterval(-1.5 * 3600)),               // clamps to first seen (1.5h)
    item("w3", "wire", hoursAgo: 2),
    item("w4", "wire", hoursAgo: 3),
    item("w5", "wire", hoursAgo: 4),
    item("a1", "atlas", hoursAgo: 5, imageURL: image("a1")),
    item("x1", "loose", hoursAgo: 6),
    TodayItem(id: "und", feedID: "byte", firstSeenAt: now.addingTimeInterval(-8 * 3600)),  // undated
    item("y-b", "byte", hoursAgo: 20),                                        // tie with y-a: id breaks it
    item("y-a", "ledger", hoursAgo: 20),
    item("r1", "atlas", hoursAgo: 22, unread: false),
    item("k1", "byte", hoursAgo: 50),                                         // Tue 13:00
    item("k2", "loose", hoursAgo: 70),                                        // Mon 17:00
    item("o1", "atlas", hoursAgo: 100),                                       // Sun 11:00 (last week)
    item("z1", "zine", hoursAgo: 110),                                        // older than atlas's o1
    item("o2", "wire", hoursAgo: 130),
    item("out", "wire", hoursAgo: 200),                                       // outside the window
    item("orphan", "gone", hoursAgo: 1),                                      // unknown feed
  ]
  static let magazine = TodayLibrarySnapshot(feeds: feeds, folders: folders, items: magazineItems)
  /// What `magazine` shows by default (unread, known feed, in window).
  static let magazineUnread: Set = [
    "w1", "b1", "l1", "fut", "w3", "w4", "w5", "a1", "x1", "und", "y-a", "y-b", "k1", "k2", "o1", "z1", "o2",
  ]
  static let magazineRead: Set = ["w0", "r1"]

  /// `magazine` plus unread items newer than b1 whose image URLs are not usable http(s) links.
  static let unusableImageItems = [
    item("blank", "byte", hoursAgo: 0.25, imageURL: "   "),
    item("ftp", "ledger", hoursAgo: 0.3, imageURL: "ftp://img.test/ftp.jpg"),
    item("nohost", "atlas", hoursAgo: 0.33, imageURL: "https:///nohost.jpg"),
    item("relative", "loose", hoursAgo: 0.36, imageURL: "/a.jpg"),
  ]
  static let unusableImages = TodayLibrarySnapshot(
    feeds: feeds, folders: folders, items: magazineItems + unusableImageItems)

  /// Same library with no images at all.
  static let textOnly = TodayLibrarySnapshot(
    feeds: feeds, folders: folders, items: magazineItems.map { var i = $0; i.imageURL = nil; return i })

  /// Every in-window item is read.
  static let allRead = TodayLibrarySnapshot(
    feeds: feeds, folders: folders, items: magazineItems.map { var i = $0; i.isUnread = false; return i })

  static let single = TodayLibrarySnapshot(
    feeds: feeds, folders: folders, items: [item("solo", "byte", hoursAgo: 30)])
  static let pair = TodayLibrarySnapshot(
    feeds: feeds, folders: folders, items: [item("p2", "atlas", hoursAgo: 3), item("p1", "wire", hoursAgo: 0.5)])
}

private func compose(
  _ snapshot: TodayLibrarySnapshot = Fixture.magazine, _ sectioning: TodaySectioning = .time,
  cap: Int? = nil, perFeed: Int? = nil, includeRead: Bool = false
) -> TodayLayout {
  TodayComposer(clock: FixedTodayClock(now), calendar: calendar).compose(
    snapshot,
    settings: TodaySettings(
      sectioning: sectioning, window: window, maxCardsPerSection: cap,
      maxCardsPerFeedPerSection: perFeed.map { PerFeedCap($0)! }, includeRead: includeRead))
}

// MARK: - Structural snapshot

/// One line per layout element: `empty: …`, `hero: id (image|text)`, `<section id>: ids | hidden: ids`.
private func render(_ layout: TodayLayout) -> String {
  var lines: [String] = []
  if let empty = layout.emptyState { lines.append("empty: \(empty)") }
  if let hero = layout.hero { lines.append("hero: \(hero.itemID) (\(hero.isTextOnly ? "text" : "image"))") }
  for section in layout.sections {
    var line = "\(section.id): " + section.cards.map(\.itemID).joined(separator: ", ")
    if !section.hiddenCards.isEmpty {
      line += " | hidden: " + section.hiddenCards.map(\.itemID).joined(separator: ", ")
    }
    lines.append(line)
  }
  return lines.joined(separator: "\n")
}

/// Hero, visible and capped cards: everything the layout carries.
private func everyCard(_ layout: TodayLayout) -> [TodayCard] {
  layout.allCards + layout.sections.flatMap(\.hiddenCards)
}

/// Today's order, from public fields: newest date first, same date by item id ascending.
private func isNewestFirst(_ cards: [TodayCard]) -> Bool {
  zip(cards, cards.dropFirst()).allSatisfy { a, b in
    a.date > b.date || (a.date == b.date && a.itemID < b.itemID)
  }
}

struct TodayComposerFixtureTests {
  // MARK: Section modes

  @Test func timeModeSnapshot() {
    #expect(render(compose(Fixture.magazine, .time)) == """
      hero: b1 (image)
      time:lastHour: w1, l1
      time:earlierToday: fut, w3, w4, w5, a1, x1, und
      time:yesterday: y-a, y-b
      time:thisWeek: k1, k2
      time:older: o1, z1, o2
      """)
  }

  @Test func folderModeSnapshot() {
    #expect(render(compose(Fixture.magazine, .folder)) == """
      hero: b1 (image)
      folder:culture: a1, o1, z1
      folder:news: w1, l1, fut, w3, w4, w5, y-a, o2
      folder:tech: und, y-b, k1
      unfiled: x1, k2
      """)
  }

  @Test func bothModeSnapshot() {
    #expect(render(compose(Fixture.magazine, .both)) == """
      hero: b1 (image)
      time:lastHour/folder:news: w1, l1
      time:earlierToday/folder:culture: a1
      time:earlierToday/folder:news: fut, w3, w4, w5
      time:earlierToday/folder:tech: und
      time:earlierToday/unfiled: x1
      time:yesterday/folder:news: y-a
      time:yesterday/folder:tech: y-b
      time:thisWeek/folder:tech: k1
      time:thisWeek/unfiled: k2
      time:older/folder:culture: o1, z1
      time:older/folder:news: o2
      """)
  }

  @Test(arguments: TodaySectioning.allCases)
  func everyModeShowsTheSameCardsOnceNewestFirstWithinSections(_ mode: TodaySectioning) {
    let layout = compose(Fixture.magazine, mode)
    let ids = layout.allCards.map(\.itemID)
    #expect(ids.count == Set(ids).count)
    #expect(Set(ids) == Fixture.magazineUnread)
    #expect(layout.sections.allSatisfy { !$0.cards.isEmpty })
    for section in layout.sections {
      #expect(isNewestFirst(section.cards), "\(section.id)")
    }
  }

  @Test func timeBucketsFollowTheInjectedCalendarsTimeZone() {
    // Kiritimati is UTC+14: `now` is Fri Oct 16 05:00 there, so 10:30Z is "today" and 09:30Z is
    // yesterday (Oct 15 23:30), whatever time zone the host runs in.
    let snapshot = TodayLibrarySnapshot(feeds: Fixture.feeds, items: [
      Fixture.item("hero", "byte", hoursAgo: 0, imageURL: Fixture.image("hero")),
      Fixture.item("today", "wire", hoursAgo: 4.5),
      Fixture.item("yesterday", "wire", hoursAgo: 5.5),
    ])
    let layout = TodayComposer(clock: FixedTodayClock(now), calendar: gregorian("Pacific/Kiritimati"))
      .compose(snapshot, settings: TodaySettings(sectioning: .time, window: window))
    #expect(render(layout) == """
      hero: hero (image)
      time:earlierToday: today
      time:yesterday: yesterday
      """)
  }

  @Test func exactBoundariesOfLastHourAndWindow() {
    let snapshot = TodayLibrarySnapshot(feeds: Fixture.feeds, items: [
      Fixture.item("hero", "byte", hoursAgo: 0, imageURL: Fixture.image("hero")),
      Fixture.item("under-1h", "wire", hoursAgo: 1 - 1.0 / 3600),
      Fixture.item("exactly-1h", "wire", hoursAgo: 1),
      Fixture.item("exactly-window", "wire", hoursAgo: window / 3600),
      Fixture.item("past-window", "wire", hoursAgo: window / 3600 + 1.0 / 3600),
    ])
    #expect(render(compose(snapshot)) == """
      hero: hero (image)
      time:lastHour: under-1h
      time:earlierToday: exactly-1h
      time:older: exactly-window
      """)
  }

  // MARK: Hero

  @Test(arguments: TodaySectioning.allCases)
  func heroIsNewestUnreadWithImageAndNotRepeated(_ mode: TodaySectioning) throws {
    let layout = compose(Fixture.magazine, mode)
    let hero = try #require(layout.hero)
    #expect(hero.itemID == "b1")
    #expect(hero.style == .hero)
    #expect(hero.feedTitle == "Byte")
    #expect(layout.sections.flatMap(\.cards).allSatisfy { $0.style == .standard && $0.itemID != "b1" })
    #expect(layout.orderedItemIDs.first == "b1")
  }

  @Test func unusableImagesNeverWinTheHeroAndRenderAsText() {
    let layout = compose(Fixture.unusableImages, .time)
    #expect(render(layout) == """
      hero: b1 (image)
      time:lastHour: w1, blank, ftp, nohost, relative, l1
      time:earlierToday: fut, w3, w4, w5, a1, x1, und
      time:yesterday: y-a, y-b
      time:thisWeek: k1, k2
      time:older: o1, z1, o2
      """)
    let unusable = Set(Fixture.unusableImageItems.map(\.id))
    let cards = layout.allCards.filter { unusable.contains($0.itemID) }
    #expect(cards.count == unusable.count)
    #expect(cards.allSatisfy { $0.isTextOnly })
    #expect(layout.allCards.first { $0.itemID == "a1" }?.isTextOnly == false)
  }

  @Test func heroFallsBackToTextForwardNewestWhenNoImages() {
    #expect(render(compose(Fixture.textOnly, .time)) == """
      hero: w1 (text)
      time:lastHour: b1, l1
      time:earlierToday: fut, w3, w4, w5, a1, x1, und
      time:yesterday: y-a, y-b
      time:thisWeek: k1, k2
      time:older: o1, z1, o2
      """)
  }

  @Test func readItemBecomesHeroOnlyWhenReadItemsAreIncluded() {
    #expect(compose(Fixture.magazine).hero?.itemID == "b1")
    let layout = compose(Fixture.magazine, includeRead: true)
    #expect(layout.hero?.itemID == "w0")
    #expect(layout.hero?.isUnread == false)
    #expect(layout.sections.first?.cards.map(\.itemID) == ["w1", "b1", "l1"])
  }

  @Test(arguments: [0, 1, 2])
  func capsNeverAffectTheHero(_ cap: Int) {
    #expect(compose(Fixture.magazine, cap: cap, perFeed: 1).hero?.itemID == "b1")
  }

  // MARK: Caps

  @Test func sectionCapKeepsNewestAndReportsTheRestInOrder() {
    #expect(render(compose(Fixture.magazine, .time, cap: 2)) == """
      hero: b1 (image)
      time:lastHour: w1, l1
      time:earlierToday: fut, w3 | hidden: w4, w5, a1, x1, und
      time:yesterday: y-a, y-b
      time:thisWeek: k1, k2
      time:older: o1, z1 | hidden: o2
      """)
  }

  @Test func perFeedCapOverflowsLaterBeforeSectionCapHides() {
    // Per-feed 1 moves wire's extra cards to later buckets; then the section cap of 3 hides.
    #expect(render(compose(Fixture.magazine, .time, cap: 3, perFeed: 1)) == """
      hero: b1 (image)
      time:lastHour: w1, l1
      time:earlierToday: fut, w3, a1 | hidden: x1, und
      time:yesterday: w4, y-a, y-b
      time:thisWeek: w5, k1, k2
      time:older: o1, z1, o2
      """)
  }

  @Test func folderModePerFeedOverflowStaysInItsFolderNewestFirst() {
    // Each folder is the last (only) section of its own lane: atlas's o1 overflows but stays in
    // culture, re-sorted ahead of zine's older z1; nothing moves into news, tech or unfiled.
    #expect(render(compose(Fixture.magazine, .folder, perFeed: 1)) == """
      hero: b1 (image)
      folder:culture: a1, o1, z1
      folder:news: w1, l1, fut, w3, w4, w5, y-a, o2
      folder:tech: und, y-b, k1
      unfiled: x1, k2
      """)
  }

  @Test func bothModePerFeedOverflowMovesToLaterBucketsOfTheSameFolder() {
    // wire's w4, w5 overflow from earlierToday/news to yesterday/news, then w5 to older/news (the
    // news lane tail, which keeps leftover o2). Other folders' sections are untouched.
    #expect(render(compose(Fixture.magazine, .both, perFeed: 1)) == """
      hero: b1 (image)
      time:lastHour/folder:news: w1, l1
      time:earlierToday/folder:culture: a1
      time:earlierToday/folder:news: fut, w3
      time:earlierToday/folder:tech: und
      time:earlierToday/unfiled: x1
      time:yesterday/folder:news: w4, y-a
      time:yesterday/folder:tech: y-b
      time:thisWeek/folder:tech: k1
      time:thisWeek/unfiled: k2
      time:older/folder:culture: o1, z1
      time:older/folder:news: w5, o2
      """)
    #expect(render(compose(Fixture.magazine, .both, cap: 1, perFeed: 1)) == """
      hero: b1 (image)
      time:lastHour/folder:news: w1 | hidden: l1
      time:earlierToday/folder:culture: a1
      time:earlierToday/folder:news: fut | hidden: w3
      time:earlierToday/folder:tech: und
      time:earlierToday/unfiled: x1
      time:yesterday/folder:news: w4 | hidden: y-a
      time:yesterday/folder:tech: y-b
      time:thisWeek/folder:tech: k1
      time:thisWeek/unfiled: k2
      time:older/folder:culture: o1 | hidden: z1
      time:older/folder:news: w5 | hidden: o2
      """)
  }

  @Test func capOfZeroIsCountsOnly() {
    let layout = compose(Fixture.magazine, .folder, cap: 0)
    #expect(layout.hero?.itemID == "b1")
    #expect(layout.sections.allSatisfy { $0.cards.isEmpty })
    #expect(layout.sections.map(\.id) == ["folder:culture", "folder:news", "folder:tech", "unfiled"])
    #expect(layout.sections.map(\.hiddenCount) == [3, 8, 3, 2])
  }

  @Test(arguments: TodaySectioning.allCases, [nil, 0, 1, 2, 5] as [Int?])
  func capsHideButNeverLoseOrDuplicateCards(_ mode: TodaySectioning, _ cap: Int?) {
    for perFeed in [nil, 1, 2] as [Int?] {
      let label = "\(mode) cap \(String(describing: cap)) perFeed \(String(describing: perFeed))"
      let layout = compose(Fixture.magazine, mode, cap: cap, perFeed: perFeed)
      let ids = everyCard(layout).map(\.itemID)
      #expect(ids.count == Set(ids).count, "\(label)")
      #expect(Set(ids) == Fixture.magazineUnread, "\(label)")
      for section in layout.sections {
        if let cap { #expect(section.cards.count <= cap, "\(label) \(section.id)") }
        if !section.hiddenCards.isEmpty { #expect(section.cards.count == cap, "\(label) \(section.id)") }
        // The cap hides the oldest: no hidden card is newer than a visible one.
        #expect(isNewestFirst(section.cards + section.hiddenCards), "\(label) \(section.id)")
      }
    }
  }

  // MARK: Unread-only

  @Test(arguments: TodaySectioning.allCases, [nil, 1] as [Int?])
  func defaultIsUnreadOnlyEverywhereIncludingCappedCards(_ mode: TodaySectioning, _ cap: Int?) {
    let cards = everyCard(compose(Fixture.magazine, mode, cap: cap))
    #expect(cards.allSatisfy { $0.isUnread })
    #expect(Set(cards.map(\.itemID)).isDisjoint(with: Fixture.magazineRead))
  }

  @Test(arguments: TodaySectioning.allCases)
  func includeReadAddsReadCardsMarkedRead(_ mode: TodaySectioning) {
    let cards = everyCard(compose(Fixture.magazine, mode, includeRead: true))
    #expect(Set(cards.map(\.itemID)) == Fixture.magazineUnread.union(Fixture.magazineRead))
    #expect(Set(cards.filter { !$0.isUnread }.map(\.itemID)) == Fixture.magazineRead)
  }

  @Test func includeReadTimeSnapshot() {
    #expect(render(compose(Fixture.magazine, .time, includeRead: true)) == """
      hero: w0 (image)
      time:lastHour: w1, b1, l1
      time:earlierToday: fut, w3, w4, w5, a1, x1, und
      time:yesterday: y-a, y-b, r1
      time:thisWeek: k1, k2
      time:older: o1, z1, o2
      """)
  }

  @Test(arguments: TodaySectioning.allCases)
  func allReadIsAllCaughtUpUnlessReadIncluded(_ mode: TodaySectioning) {
    #expect(render(compose(Fixture.allRead, mode)) == "empty: allCaughtUp")
    let shown = compose(Fixture.allRead, mode, includeRead: true)
    #expect(shown.emptyState == nil)
    #expect(shown.hero?.itemID == "w0")
  }

  // MARK: Empty / tiny inputs

  @Test(arguments: TodaySectioning.allCases)
  func emptyInputsMapToTheirEmptyStates(_ mode: TodaySectioning) {
    let cases: [(String, TodayLibrarySnapshot, TodayEmptyState)] = [
      ("nothing", TodayLibrarySnapshot(), .noFeeds),
      ("items but no feeds", TodayLibrarySnapshot(items: Fixture.magazineItems), .noFeeds),
      ("feeds only", TodayLibrarySnapshot(feeds: Fixture.feeds, folders: Fixture.folders), .noItems),
      ("only orphaned items", TodayLibrarySnapshot(
        feeds: Fixture.feeds, items: Fixture.magazineItems.filter { $0.id == "orphan" }), .noItems),
      ("only out-of-window items", TodayLibrarySnapshot(
        feeds: Fixture.feeds, items: Fixture.magazineItems.filter { $0.id == "out" }), .noItems),
      ("all read", Fixture.allRead, .allCaughtUp),
    ]
    for (name, snapshot, expected) in cases {
      for cap in [nil, 0] as [Int?] {
        let layout = compose(snapshot, mode, cap: cap, perFeed: 1)
        #expect(layout.emptyState == expected, "\(name)")
        #expect(layout.hero == nil && layout.sections.isEmpty && layout.orderedItemIDs.isEmpty, "\(name)")
        #expect(layout.generatedAt == now, "\(name)")
      }
    }
  }

  @Test(arguments: TodaySectioning.allCases)
  func singleItemIsHeroOnly(_ mode: TodaySectioning) {
    let layout = compose(Fixture.single, mode, cap: 0)
    #expect(render(layout) == "hero: solo (text)")
    #expect(layout.emptyState == nil)
    #expect(layout.orderedItemIDs == ["solo"])
  }

  @Test func pairIsHeroPlusOneCardInEveryMode() {
    #expect(render(compose(Fixture.pair, .time)) == "hero: p1 (text)\ntime:earlierToday: p2")
    #expect(render(compose(Fixture.pair, .folder)) == "hero: p1 (text)\nfolder:culture: p2")
    #expect(render(compose(Fixture.pair, .both)) == "hero: p1 (text)\ntime:earlierToday/folder:culture: p2")
  }

  // MARK: Determinism

  @Test(arguments: TodaySectioning.allCases)
  func sameInputsGiveIdenticalLayouts(_ mode: TodaySectioning) {
    let first = compose(Fixture.magazine, mode, cap: 3, perFeed: 1)
    for _ in 0..<5 { #expect(compose(Fixture.magazine, mode, cap: 3, perFeed: 1) == first) }
    // Instance (injected clock) and static (explicit now) entry points agree.
    let settings = TodaySettings(
      sectioning: mode, window: window, maxCardsPerSection: 3, maxCardsPerFeedPerSection: PerFeedCap(1))
    #expect(TodayComposer.compose(Fixture.magazine, settings: settings, now: now, calendar: calendar) == first)
    #expect(first.generatedAt == now)
  }

  @Test(arguments: TodaySectioning.allCases)
  func inputOrderDoesNotChangeTheLayout(_ mode: TodaySectioning) {
    let expected = compose(Fixture.magazine, mode, cap: 3, perFeed: 1, includeRead: true)
    for seed in UInt64(1)...25 {
      var rng = SplitMix64(seed: seed)
      let shuffled = TodayLibrarySnapshot(
        feeds: Fixture.feeds.shuffled(using: &rng),
        folders: Fixture.folders.shuffled(using: &rng),
        items: Fixture.magazineItems.shuffled(using: &rng))
      #expect(compose(shuffled, mode, cap: 3, perFeed: 1, includeRead: true) == expected, "seed \(seed)")
    }
  }

  @Test func layoutDependsOnTheInjectedNowOnly() {
    // Same snapshot one day later (Fri Oct 16 15:00): everything ages a day and o2 leaves the window;
    // nothing reads the wall clock.
    let later = now.addingTimeInterval(86_400)
    let settings = TodaySettings(sectioning: .time, window: window)
    let layout = TodayComposer(clock: FixedTodayClock(later), calendar: calendar)
      .compose(Fixture.magazine, settings: settings)
    #expect(layout.generatedAt == later)
    #expect(render(layout) == """
      hero: b1 (image)
      time:yesterday: w1, l1, fut, w3, w4, w5, a1, x1, und
      time:thisWeek: y-a, y-b, k1, k2
      time:older: o1, z1
      """)
    #expect(layout == TodayComposer.compose(Fixture.magazine, settings: settings, now: later, calendar: calendar))
  }
}

/// Small seeded generator so shuffles are reproducible across runs and platforms.
private struct SplitMix64: RandomNumberGenerator {
  var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
