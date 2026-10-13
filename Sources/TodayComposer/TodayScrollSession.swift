import Foundation

/// Scroll-session stability contract for Today (AUR-31). Pure value type; no UI types.
///
/// Contract for Platform UI consumers:
/// - Render ``displayed``, never a freshly composed layout directly. Feed every new
///   ``TodayComposer`` result in through ``receive(_:isAtTop:)``.
/// - While the user is scrolled away from the top, ``displayed`` keeps its structure: the same
///   cards, in the same sections, in the same order, with the same hero. Only card *content* of
///   already-displayed items (title, read state, image…) refreshes in place. Cards that disappear
///   upstream (e.g. read elsewhere) stay put until the next apply. Nothing is inserted above the
///   reader, so scroll anchors never jump.
/// - Items in the latest layout that aren't displayed are surfaced by ``newStories`` (count + ids
///   in display order) for a gentle, non-modal "N new stories" affordance. `nil` = show nothing.
/// - The latest layout is applied (and the affordance cleared) when the user accepts it
///   (``acceptNewStories()``, e.g. taps the pill) or returns to the top (``didReturnToTop()``).
///   A layout received while already at the top, or while ``displayed`` is an empty state, is
///   applied immediately.
/// - The view should restore/keep its scroll anchor by ``TodayCard/id`` and, after accepting from
///   the pill, scroll to the top.
public struct TodayScrollSession: Equatable, Sendable {
  /// What the UI renders.
  public private(set) var displayed: TodayLayout
  /// Latest composed layout not yet applied; `nil` when ``displayed`` is current.
  public private(set) var pending: TodayLayout?

  public init(initial: TodayLayout = TodayLayout(generatedAt: .distantPast, hero: nil, sections: [], emptyState: .noItems)) {
    self.displayed = initial
  }

  /// Gentle affordance state; `nil` when there is nothing new to announce.
  public var newStories: TodayNewStoriesAffordance? {
    guard let pending else { return nil }
    let shown = Set(displayed.allCards.map(\.itemID))
    let new = pending.allCards.map(\.itemID).filter { !shown.contains($0) }
    return new.isEmpty ? nil : TodayNewStoriesAffordance(count: new.count, itemIDs: new)
  }

  /// Ingests a newly composed layout. `isAtTop`: the list is scrolled to (or near) its top.
  public mutating func receive(_ layout: TodayLayout, isAtTop: Bool) {
    if isAtTop || displayed.emptyState != nil || displayed.allCards.isEmpty {
      apply(layout)
      return
    }
    pending = layout
    refreshInPlace(from: layout)
  }

  /// The user tapped the new-stories affordance.
  public mutating func acceptNewStories() { if let pending { apply(pending) } }

  /// The user scrolled back to the top.
  public mutating func didReturnToTop() { if let pending { apply(pending) } }

  private mutating func apply(_ layout: TodayLayout) {
    displayed = layout
    pending = nil
  }

  /// Updates content of displayed cards without touching structure (ids, order, sections, style).
  private mutating func refreshInPlace(from layout: TodayLayout) {
    let latest = Dictionary(layout.allCards.map { ($0.itemID, $0) }, uniquingKeysWith: { a, _ in a })
    func refreshed(_ card: TodayCard) -> TodayCard {
      guard var fresh = latest[card.itemID] else { return card }
      fresh.style = card.style
      return fresh
    }
    displayed.hero = displayed.hero.map(refreshed)
    for i in displayed.sections.indices {
      displayed.sections[i].cards = displayed.sections[i].cards.map(refreshed)
    }
  }
}

/// Data for a "N new stories" pill. Presentation (copy, styling, placement) is up to the UI.
public struct TodayNewStoriesAffordance: Equatable, Sendable {
  public var count: Int
  /// New item ids in the latest layout's display order (hero first).
  public var itemIDs: [String]

  public init(count: Int, itemIDs: [String]) {
    self.count = count
    self.itemIDs = itemIDs
  }
}
