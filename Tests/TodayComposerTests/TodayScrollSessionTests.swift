import Foundation
import Testing
@testable import TodayComposer

// AUR-31: scroll-session stability / new-stories affordance. Structural assertions only.
private let t0 = Date(timeIntervalSince1970: 1_791_817_200)

private func card(_ id: String, minutesAgo: Double = 0, unread: Bool = true, title: String? = nil) -> TodayCard {
  TodayCard(itemID: id, feedID: "f1", title: title ?? "T-\(id)", date: t0.addingTimeInterval(-minutesAgo * 60), isUnread: unread)
}

private func layout(hero: String?, _ sections: [(TodaySectionKind, [TodayCard])], at: Date = t0) -> TodayLayout {
  TodayLayout(
    generatedAt: at,
    hero: hero.map { var c = card($0); c.style = .hero; return c },
    sections: sections.map { TodaySection(kind: $0.0, cards: $0.1) })
}

private let initial = layout(hero: "h", [(.time(.lastHour), [card("a"), card("b")]), (.time(.yesterday), [card("c")])])
// Two new stories arrive: "n1" becomes the hero, "n2" lands at the top of last hour; old hero demoted.
private let refreshed = layout(
  hero: "n1",
  [(.time(.lastHour), [card("n2"), card("h"), card("a"), card("b")]), (.time(.yesterday), [card("c")])],
  at: t0.addingTimeInterval(600))

private func ids(_ l: TodayLayout) -> [String] { l.allCards.map(\.itemID) }

struct TodayScrollSessionTests {
  @Test func firstLayoutIsShownImmediately() {
    var s = TodayScrollSession()
    s.receive(initial, isAtTop: false)
    #expect(s.displayed == initial)
    #expect(s.newStories == nil)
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
    #expect(s.newStories == TodayNewStoriesAffordance(count: 2, itemIDs: ["n1", "n2"]))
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

  @Test func cardsDroppedUpstreamStayInPlaceDuringSession() {
    var s = TodayScrollSession(initial: initial)
    var next = initial
    next.sections[0].cards.remove(at: 0)  // "a" read elsewhere
    s.receive(next, isAtTop: false)
    #expect(ids(s.displayed) == ids(initial))
  }

  @Test func acceptingAppliesLatestAndClearsAffordance() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.acceptNewStories()
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
  }

  @Test func returningToTopAppliesLatest() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    s.didReturnToTop()
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
  }

  @Test func arrivalWhileAtTopAppliesImmediately() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: true)
    #expect(s.displayed == refreshed)
    #expect(s.newStories == nil)
  }

  @Test func successiveArrivalsAccumulateWithoutDuplicates() {
    var s = TodayScrollSession(initial: initial)
    s.receive(refreshed, isAtTop: false)
    var third = refreshed
    third.sections[0].cards.insert(card("n3"), at: 0)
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
}
