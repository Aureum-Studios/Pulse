import Foundation
import Testing
@testable import TodayComposer

// AUR-31: scroll-session stability / new-stories affordance. Structural assertions only.
private let t0 = Date(timeIntervalSince1970: 1_791_817_200)

/// `minutesAgo` < 0 means newer than every card in `initial` (an arrival).
private func card(
  _ id: String, minutesAgo: Double = 30, unread: Bool = true, title: String? = nil, style: TodayCardStyle = .standard
) -> TodayCard {
  TodayCard(
    itemID: id, feedID: "f1", title: title ?? "T-\(id)", date: t0.addingTimeInterval(-minutesAgo * 60),
    isUnread: unread, style: style)
}

private func hero(_ id: String, minutesAgo: Double = 30) -> TodayCard { card(id, minutesAgo: minutesAgo, style: .hero) }

private func layout(
  hero h: TodayCard?, _ sections: [(TodaySectionKind, [TodayCard])], hidden: [Int] = [],
  hiddenIDs: [[String]] = [], at: Date = t0
) -> TodayLayout {
  TodayLayout(
    generatedAt: at, hero: h,
    sections: sections.enumerated().map { i, s in
      TodaySection(
        kind: s.0, cards: s.1, hiddenCount: i < hidden.count ? hidden[i] : 0,
        hiddenItemIDs: i < hiddenIDs.count ? hiddenIDs[i] : [])
    })
}

private let initial = layout(
  hero: hero("h"), [(.time(.lastHour), [card("a"), card("b")]), (.time(.yesterday), [card("c")])])
// Two new stories arrive: "n1" becomes the hero, "n2" lands at the top of last hour; old hero demoted.
private let refreshed = layout(
  hero: hero("n1", minutesAgo: -5),
  [(.time(.lastHour), [card("n2", minutesAgo: -2), card("h"), card("a"), card("b")]), (.time(.yesterday), [card("c")])],
  at: t0.addingTimeInterval(600))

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

  // MARK: Style retention (B6)

  @Test func demotedHeroKeepsHeroStyleAndPromotedCardKeepsStandard() {
    var s = TodayScrollSession(initial: initial)
    // Upstream swaps: "a" becomes hero, "h" is demoted into the section.
    s.receive(layout(hero: hero("a"), [(.time(.lastHour), [card("h"), card("b")]), (.time(.yesterday), [card("c")])]), isAtTop: false)
    #expect(s.displayed.hero?.itemID == "h")
    #expect(s.displayed.hero?.style == .hero)
    #expect(s.displayed.sections[0].cards[0].itemID == "a")
    #expect(s.displayed.sections[0].cards[0].style == .standard)
  }

  // MARK: Held cards (B1)

  @Test func cardsDroppedUpstreamStayInPlaceAsHeldAndRead() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.remove(at: 0)  // "a" read in-app; includeRead=false drops it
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

  @Test func hiddenCountRefreshesWhileHeld() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].hiddenCount = 3
    next.sections.remove(at: 1)  // yesterday section gone upstream -> nothing hidden there
    s.receive(next, isAtTop: false)
    #expect(s.displayed.sections[0].hiddenCount == 3)
    #expect(s.displayed.sections[1].hiddenCount == 0)
  }

  // MARK: Arrival semantics (B2)

  @Test func itemRevealedBySectionCapIsNotNew() {
    let capped = layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("b")])], hidden: [1], hiddenIDs: [["old"]])
    var s = TodayScrollSession(initial: capped)
    // "a" read -> older "old" surfaces from under the cap.
    s.receive(layout(hero: hero("h"), [(.time(.lastHour), [card("b"), card("old", minutesAgo: 90)])]), isAtTop: false)
    #expect(s.newStories == nil)
    #expect(s.hasPendingChanges)
  }

  @Test func itemMarkedUnreadAgainIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    var dropped = initial
    dropped.sections[1].cards = []
    s.receive(dropped, isAtTop: true)  // "c" read, applied
    s.receive(initial, isAtTop: false)  // "c" marked unread again
    #expect(s.newStories == nil)
  }

  @Test func newStoryStaysCountedUntilApplied() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["n1", "n2"])
  }

  @Test func appliedStoriesAreNotNewAgain() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.acceptNewStories()
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories == nil)
  }

  @Test func duplicateIDsInLatestCountOnce() {
    var s = TodayScrollSession(initial: initial)
    var dup = refreshed
    dup.sections[1].cards.append(card("n2", minutesAgo: -2))
    s.receive(dup, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["n1", "n2"])
    #expect(s.newStories?.count == 2)
  }

  @Test func orderedItemIDsIsDedupedFirstWins() {
    let l = layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("h"), card("b")]), (.time(.older), [card("a"), card("c")])])
    #expect(l.orderedItemIDs == ["h", "a", "b", "c"])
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
    third.sections[0].cards.insert(card("n3", minutesAgo: -1), at: 0)
    s.receive(third, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
    #expect(s.newStories?.itemIDs == ["n1", "n3", "n2"])
    #expect(s.newStories?.count == 3)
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

  // MARK: Folder / both sectioning (B6)

  @Test func bothSectioningKeepsFolderSectionsStable() {
    let news = TodaySectionKind.timeAndFolder(.lastHour, .folder(id: "news", name: "News"))
    let tech = TodaySectionKind.timeAndFolder(.lastHour, .folder(id: "tech", name: "Tech"))
    let start = layout(hero: hero("h"), [(news, [card("a")]), (.timeAndFolder(.lastHour, .unfiled), [card("u")])])
    var s = TodayScrollSession(initial: start)
    // A new folder section appears above and an item arrives in "news".
    let next = layout(
      hero: hero("h"),
      [(tech, [card("t1", minutesAgo: -1)]), (news, [card("n", minutesAgo: -2), card("a")]), (.timeAndFolder(.lastHour, .unfiled), [card("u")])])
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
    // Rename sorts "b" first upstream; displayed section order is held.
    s.receive(layout(hero: hero("h"), [(.folder(id: "b", name: "Aardvark"), [card("y")]), (.folder(id: "a", name: "Alpha"), [card("x")])]), isAtTop: false)
    #expect(s.displayed.sections.map(\.id) == ["folder:a", "folder:b"])
    #expect(s.newStories == nil)
  }

  @Test func affordanceCountIsDerivedFromIDs() {
    #expect(TodayNewStoriesAffordance(itemIDs: ["x", "y"]).count == 2)
  }

  // MARK: r2 mutation killers

  @Test func itemSeenBeforeApplyIsNotNewAfterApply() {
    for viaAccept in [true, false] {
      var s = TodayScrollSession(initial: initial)
      var withHidden = refreshed
      withHidden.sections[1].hiddenItemIDs = ["capped"]
      withHidden.sections[1].hiddenCount = 1
      s.receive(withHidden, isAtTop: false)
      if viaAccept { s.acceptNewStories() } else { s.didReturnToTop() }
      #expect(s.pending == nil)
      var next = refreshed
      next.sections[1].cards.append(card("capped", minutesAgo: 600))  // revealed later
      s.receive(next, isAtTop: false)
      #expect(s.newStories == nil)
      #expect(s.hasPendingChanges)
    }
  }

  @Test func acceptedArrivalRemovedAndReaddedIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.acceptNewStories()
    var without = refreshed
    without.sections[0].cards.removeAll { $0.itemID == "n2" }
    s.receive(without, isAtTop: true)
    s.receive(refreshed, isAtTop: false)
    #expect(s.newStories == nil)
  }

  // Q-A: arrival, not date, decides. Backdated / new-feed items get the pill.
  @Test func backdatedArrivalIsNew() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[1].cards.append(card("backdated", minutesAgo: 60 * 30))
    s.receive(next, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["backdated"])
  }

  @Test func unseenItemWithSameDateAsShownCardsIsNew() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.append(card("same"))
    s.receive(next, isAtTop: false)
    #expect(s.newStories?.itemIDs == ["same"])
  }

  @Test func capRevealFromLaterReceivedLayoutIsNotNew() {
    var s = TodayScrollSession(initial: initial)
    var capped = initial
    capped.sections[1].hiddenItemIDs = ["old"]
    capped.sections[1].hiddenCount = 1
    s.receive(capped, isAtTop: false)
    var revealed = initial
    revealed.sections[1].cards.append(card("old", minutesAgo: 600))
    s.receive(revealed, isAtTop: false)
    #expect(s.newStories == nil)
  }

  /// Documented limitation: a layout built without `hiddenItemIDs` can't tell a cap reveal apart.
  @Test func capRevealWithoutHiddenIDsCountsAsNew() {
    let capped = layout(hero: hero("h"), [(.time(.lastHour), [card("a")])], hidden: [1])
    var s = TodayScrollSession(initial: capped)
    s.receive(layout(hero: hero("h"), [(.time(.lastHour), [card("a"), card("old", minutesAgo: 90)])]), isAtTop: false)
    #expect(s.newStories?.itemIDs == ["old"])
  }

  @Test func composerReportsCappedItemIDs() {
    let now = t0
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let items = (0..<4).map { TodayItem(id: "i\($0)", feedID: "f1", published: now.addingTimeInterval(Double(-$0 - 1) * 60), firstSeenAt: now) }
    let l = TodayComposer.compose(
      TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: items),
      settings: TodaySettings(maxCardsPerSection: 1), now: now, calendar: utc)
    #expect(l.sections.first?.cards.map(\.itemID) == ["i1"])
    #expect(l.sections.first?.hiddenItemIDs == ["i2", "i3"])
    #expect(l.sections.first?.hiddenCount == 2)
  }

  @Test func heldSectionGoneUpstreamResetsNonZeroHiddenCount() {
    let start = layout(
      hero: hero("h"), [(.time(.lastHour), [card("a")]), (.time(.yesterday), [card("c")])], hidden: [2, 4])
    var s = TodayScrollSession(initial: start)
    var next = start
    next.sections.remove(at: 1)
    s.receive(next, isAtTop: false)
    #expect(s.displayed.sections.map(\.id) == start.sections.map(\.id))
    #expect(s.displayed.sections[0].hiddenCount == 2)
    #expect(s.displayed.sections[1].hiddenCount == 0)
  }
}
