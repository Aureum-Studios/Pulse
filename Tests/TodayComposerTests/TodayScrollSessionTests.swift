import Foundation
import Testing
@testable import TodayComposer

// AUR-31: scroll-session stability / new-stories affordance. Structural assertions only.
// `initial` is composed at t0, so its apply cutoff is t0. Arrivals have firstSeenAt > t0.
private let t0 = Date(timeIntervalSince1970: 1_791_817_200)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

/// `seen`: minutes relative to t0 of `firstSeenAt` (default: an hour before t0, i.e. not new).
private func card(
  _ id: String, minutesAgo: Double = 30, seen: Double = -60, unread: Bool = true, title: String? = nil,
  style: TodayCardStyle = .standard
) -> TodayCard {
  TodayCard(
    itemID: id, feedID: "f1", title: title ?? "T-\(id)", date: t0.addingTimeInterval(-minutesAgo * 60),
    firstSeenAt: at(seen), isUnread: unread, style: style)
}

private func hero(_ id: String, seen: Double = -60) -> TodayCard { card(id, seen: seen, style: .hero) }

private func layout(
  hero h: TodayCard?, _ sections: [(TodaySectionKind, [TodayCard])], hidden: [[TodayCard]] = [], at gen: Date = t0
) -> TodayLayout {
  TodayLayout(
    generatedAt: gen, hero: h,
    sections: sections.enumerated().map { i, s in
      TodaySection(kind: s.0, cards: s.1, hiddenCards: i < hidden.count ? hidden[i] : [])
    })
}

private let initial = layout(
  hero: hero("h"), [(.time(.lastHour), [card("a"), card("b")]), (.time(.yesterday), [card("c")])])
// Two new stories arrive after t0: "n1" becomes the hero, "n2" lands at the top; old hero demoted.
private let refreshed = layout(
  hero: hero("n1", seen: 5),
  [(.time(.lastHour), [card("n2", minutesAgo: -2, seen: 6), card("h"), card("a"), card("b")]), (.time(.yesterday), [card("c")])],
  at: at(10))

private func ids(_ l: TodayLayout) -> [String] { l.allCards.map(\.itemID) }

struct TodayScrollSessionTests {
  @Test func firstLayoutIsShownImmediately() {
    var s = TodayScrollSession()
    s.receive(initial, isAtTop: false)
    #expect(s.displayed == initial)
    #expect(s.newStories == nil)
    #expect(s.pending == nil)
  }

  @Test func newItemsWhileScrolledDoNotMoveDisplayedPositions() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.displayed.hero?.itemID == "h")
    #expect(s.displayed.sections.map(\.id) == initial.sections.map(\.id))
  }

  @Test func newItemsAreReportedBehindAffordance() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories == TodayNewStoriesAffordance(itemIDs: ["n1", "n2"]))
    #expect(s.newStories?.count == 2)
  }

  @Test func displayedCardContentRefreshesInPlace() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards[1] = card("b", unread: false, title: "Edited")
    s.receive(next, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.displayed.sections[0].cards[1].title == "Edited")
    #expect(s.displayed.sections[0].cards[1].isUnread == false)
    #expect(s.newStories == nil)
  }

  @Test func heroContentRefreshesInPlace() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.hero?.title = "New hero title"
    next.hero?.imageURL = "https://x/img.png"
    s.receive(next, isAtTop: false)
    #expect(s.displayed.hero?.title == "New hero title")
    #expect(s.displayed.hero?.imageURL == "https://x/img.png")
  }

  @Test func demotedHeroKeepsHeroStyleAndPromotedCardKeepsStandard() {
    var s = TodayScrollSession(initial: initial)
    s.receive(layout(hero: hero("a"), [(.time(.lastHour), [card("h"), card("b")]), (.time(.yesterday), [card("c")])]), isAtTop: false)
    #expect(s.displayed.hero?.itemID == "h")
    #expect(s.displayed.hero?.style == .hero)
    #expect(s.displayed.sections[0].cards[0].itemID == "a")
    #expect(s.displayed.sections[0].cards[0].style == .standard)
  }

  // MARK: Held cards

  @Test func cardsDroppedUpstreamStayInPlaceAsHeldAndRead() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.remove(at: 0)
    s.receive(next, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.heldItemIDs == ["a"])
    #expect(s.displayed.sections[0].cards[0].isUnread == false)
    #expect(s.displayed.sections[0].cards[1].isUnread == true)
  }

  @Test func heldCardThatReturnsIsNoLongerHeld() {
    var s = TodayScrollSession(initial: initial)
    var dropped = initial
    dropped.sections[0].cards.remove(at: 0)
    s.receive(dropped, isAtTop: false)
    s.receive(initial, isAtTop: false)
    #expect(s.heldItemIDs.isEmpty)
    #expect(s.displayed.sections[0].cards[0].isUnread == true)
  }

  @Test func latestEmptyStateMarksAllHeldCardsRead() {
    var s = TodayScrollSession(initial: initial)
    s.receive(.empty(.allCaughtUp, at: t0), isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.displayed.allCards.allSatisfy { !$0.isUnread })
    #expect(s.heldItemIDs == Set(ids(initial)))
    #expect(s.newStories == nil)
    #expect(s.hasPendingChanges)
    s.didReturnToTop()
    #expect(s.displayed.emptyState == .allCaughtUp)
  }

  @Test func hiddenCardsRefreshWhileHeld() {
    let start = layout(
      hero: hero("h"), [(.time(.lastHour), [card("a")]), (.time(.yesterday), [card("c")])],
      hidden: [[card("x"), card("y")], [card("z")]])
    var s = TodayScrollSession(initial: start)
    var next = start
    next.sections[0].hiddenCards = [card("x"), card("y"), card("w")]
    next.sections.remove(at: 1)  // section gone upstream -> nothing hidden there
    s.receive(next, isAtTop: false)
    #expect(s.displayed.sections.map(\.id) == start.sections.map(\.id))
    #expect(s.displayed.sections[0].hiddenCards.map(\.itemID) == ["x", "y", "w"])
    #expect(s.displayed.sections[0].hiddenCount == 3)
    #expect(s.displayed.sections[1].hiddenCards.isEmpty)
    #expect(s.displayed.sections[1].hiddenCount == 0)
  }

  @Test func hiddenCountIsDerivedFromHiddenCards() {
    #expect(TodaySection(kind: .unfiled, cards: [], hiddenCards: [card("x"), card("y")]).hiddenCount == 2)
  }

  // MARK: Arrival (firstSeenAt) semantics

  @Test func itemRevealedBySectionCapIsNotNew() {
    let capped = layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("b")])], hidden: [[card("old", minutesAgo: 90)]])
    var s = TodayScrollSession(initial: capped)
    s.receive(layout(hero: hero("h"), [(.time(.lastHour), [card("b"), card("old", minutesAgo: 90)])], at: at(10)), isAtTop: false)
    #expect(s.newStories == nil)
    #expect(s.hasPendingChanges)
  }

  @Test func capRevealWithoutHiddenCardsIsStillNotNew() {
    // Revealed item was never in any layout, but it arrived before the last apply.
    var s = TodayScrollSession(initial: layout(hero: hero("h"), [(.time(.lastHour), [card("a")])]))
    s.receive(layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("old", minutesAgo: 90)])], at: at(10)), isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func arrivalInHiddenOverflowCountsTowardPill() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.generatedAt = at(10)
    next.sections[1].hiddenCards = [card("capped-new", seen: 4)]
    s.receive(next, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["capped-new"])
  }

  @Test func backdatedArrivalIsNew() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[1].cards.append(card("backdated", minutesAgo: 60 * 30, seen: 3))
    s.receive(next, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["backdated"])
  }

  @Test func itemMarkedUnreadAgainIsNotNew() {
    // Read for the whole session (never in any layout), then marked unread: it arrived long ago.
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[1].cards.append(card("reread", seen: -600))
    s.receive(next, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func appliedAtTopThenRemovedAndReaddedWhileScrolledIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: true)  // n2 applied at top
    var without = refreshed
    without.sections[0].cards.removeAll { $0.itemID == "n2" }
    s.receive(without, isAtTop: true)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func acceptedArrivalRemovedAndReaddedIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.acceptNewStories()
    var without = refreshed
    without.sections[0].cards.removeAll { $0.itemID == "n2" }
    s.receive(without, isAtTop: false)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func cutoffMovesToAppliedLayoutTime() {
    for viaAccept in [true, false] {
      var s = TodayScrollSession(initial: initial)
      s.receive(refreshed, isAtTop: false)  // generated at +10
      if viaAccept { s.acceptNewStories() } else { s.didReturnToTop() }
      var next = refreshed
      next.generatedAt = at(20)
      next.sections[1].cards.append(card("before", seen: 8))  // arrived before the +10 apply
      next.sections[1].cards.append(card("after", seen: 15))
      s.receive(next, isAtTop: false)
      #expect(s.newStories?.itemIDs == ["after"])
    }
  }

  @Test func itemFirstSeenExactlyAtCutoffIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.append(card("edge", seen: 0))
    s.receive(next, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func displayedCardWithFutureFirstSeenIsNotAnnounced() {
    // Clock skew: a displayed card's firstSeenAt is after the apply cutoff. It is already on screen.
    let skewed = layout(hero: hero("h"), [(.time(.lastHour), [card("future", seen: 30)])])
    var s = TodayScrollSession(initial: skewed)
    var next = skewed
    next.generatedAt = at(10)
    s.receive(next, isAtTop: false)
    #expect(s.newStories == nil)
  }

  /// Documented limitation: an item with no `firstSeenAt` is never announced.
  @Test func cardWithoutFirstSeenIsNeverNew() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.append(TodayCard(itemID: "nodate", feedID: "f1", date: t0))
    s.receive(next, isAtTop: false)
    #expect(s.newStories == nil)
    #expect(s.hasPendingChanges)
  }

  @Test func newStoryStaysCountedUntilApplied() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["n1", "n2"])
  }

  @Test func duplicateIDsInLatestCountOnce() {
    var s = TodayScrollSession(initial: initial)
    var dup = refreshed
    dup.sections[1].cards.append(card("n2", seen: 6))
    dup.sections[1].hiddenCards = [card("n1", seen: 5)]
    s.receive(dup, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["n1", "n2"])
  }

  @Test func orderedItemIDsIsDedupedFirstWins() {
    let l = layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("h"), card("b")]), (.time(.older), [card("a"), card("c")])])
    #expect(l.orderedItemIDs == ["h", "a", "b", "c"])
  }

  /// AUR-55 r1: `orderedCards` is the one order rule; `orderedItemIDs` (and the widget snapshot) derive from it.
  @Test func orderedCardsIsDedupedFirstWinsAndMatchesOrderedItemIDs() {
    let l = layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("h"), card("b")]), (.time(.older), [card("a"), card("c")])])
    #expect(l.orderedCards.map(\.itemID) == ["h", "a", "b", "c"])
    #expect(l.orderedCards.first?.style == .hero)
    #expect(l.orderedCards.map(\.itemID) == l.orderedItemIDs)
  }

  // MARK: Apply

  @Test func acceptingAppliesLatestAndClearsAffordance() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.acceptNewStories()
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
    #expect(s.pending == nil)
    #expect(s.heldItemIDs.isEmpty)
  }

  @Test func returningToTopAppliesLatest() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.didReturnToTop()
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
    #expect(s.pending == nil)
    #expect(!s.hasPendingChanges)
  }

  @Test func arrivalWhileAtTopAppliesImmediately() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: true)
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
    #expect(s.pending == nil)
  }

  @Test func reorderOnlyIsHeldWithoutPill() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.reverse()
    s.receive(next, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.newStories == nil)
    #expect(s.hasPendingChanges)
    s.didReturnToTop()
    #expect(ids(s.displayed) == ["h", "b", "a", "c"])
  }

  @Test func successiveArrivalsAccumulateWithoutDuplicates() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    var third = refreshed
    third.sections[0].cards.insert(card("n3", seen: 7), at: 0)
    s.receive(third, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.newStories?.itemIDs == ["n1", "n3", "n2"])
  }

  @Test func newItemThatDisappearsBeforeAcceptIsNotCounted() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.receive(initial, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func emptyDisplayedStateTakesFirstContentImmediately() {
    var s = TodayScrollSession(initial: .empty(.allCaughtUp, at: t0))
    s.receive(initial, isAtTop: false)
    #expect(s.displayed == initial)
    #expect(s.newStories == nil)
  }

  @Test func acceptWithNothingPendingIsNoOp() {
    var s = TodayScrollSession(initial: initial)
    s.acceptNewStories()
    s.didReturnToTop()
    #expect(s.displayed == initial)
  }

  // MARK: Folder / both sectioning

  @Test func bothSectioningKeepsFolderSectionsStable() {
    let news = TodaySectionKind.timeAndFolder(.lastHour, .folder(id: "news", name: "News"))
    let tech = TodaySectionKind.timeAndFolder(.lastHour, .folder(id: "tech", name: "Tech"))
    let start = layout(hero: hero("h"), [(news, [card("a")]), (.timeAndFolder(.lastHour, .unfiled), [card("u")])])
    var s = TodayScrollSession(initial: start)
    let next = layout(
      hero: hero("h"),
      [(tech, [card("t1", seen: 1)]), (news, [card("n", seen: 2), card("a")]), (.timeAndFolder(.lastHour, .unfiled), [card("u")])],
      at: at(5))
    s.receive(next, isAtTop: false)
    #expect(s.displayed.sections.map(\.id) == start.sections.map(\.id))
    #expect(ids(s.displayed) == ["h", "a", "u"])
    #expect(s.newStories?.itemIDs == ["t1", "n"])
    s.acceptNewStories()
    #expect(s.displayed == next)
  }

  @Test func folderSectioningKeepsOrderWhenFolderRenamed() {
    let start = layout(hero: hero("h"), [(.folder(id: "a", name: "Alpha"), [card("x")]), (.folder(id: "b", name: "Beta"), [card("y")])])
    var s = TodayScrollSession(initial: start)
    s.receive(layout(hero: hero("h"), [(.folder(id: "b", name: "Aardvark"), [card("y")]), (.folder(id: "a", name: "Alpha"), [card("x")])]), isAtTop: false)
    #expect(s.displayed.sections.map(\.id) == ["folder:a", "folder:b"])
    #expect(s.newStories == nil)
  }

  @Test func affordanceCountIsDerivedFromIDs() {
    #expect(TodayNewStoriesAffordance(itemIDs: ["x", "y"]).count == 2)
  }

  // MARK: Composer feeds the session

  @Test func composerCarriesFirstSeenAtAndHiddenCards() {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let items = (0..<4).map {
      TodayItem(id: "i\($0)", feedID: "f1", published: t0.addingTimeInterval(Double(-$0 - 1) * 60), firstSeenAt: at(Double(-$0)))
    }
    let l = TodayComposer.compose(
      TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: items),
      settings: TodaySettings(maxCardsPerSection: 1), now: t0, calendar: utc)
    #expect(l.hero?.firstSeenAt == t0)
    #expect(l.sections.first?.cards.map(\.itemID) == ["i1"])
    #expect(l.sections.first?.cards.first?.firstSeenAt == at(-1))
    #expect(l.sections.first?.hiddenCards.map(\.itemID) == ["i2", "i3"])
    #expect(l.sections.first?.hiddenCount == 2)
  }
}
