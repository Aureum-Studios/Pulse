import Foundation

/// Scroll-session stability contract for Today (AUR-31). Pure value type; no UI types.
///
/// Contract for Platform UI consumers:
/// - Render ``displayed``, never a freshly composed layout directly. Feed every new
///   ``TodayComposer`` result in through ``receive(_:isAtTop:)``.
/// - While the user is scrolled away from the top, ``displayed`` keeps its structure: the same
///   cards, in the same sections, in the same order, with the same hero, and every card keeps its
///   displayed ``TodayCardStyle``. Nothing is inserted above the reader, so anchors never jump.
///   Within that fixed structure:
///   - Cards still in the latest layout get their latest content (title, read state, image…).
///   - Cards no longer in the latest layout ("removed upstream": read, out of window, feed
///     removed) stay in place, are listed in ``heldItemIDs``, and are shown as read
///     (`isUnread == false`); other content is their last known value.
///   - Each section's `hiddenCount` is the latest layout's value for that section id, or 0 if the
///     section is gone upstream.
/// - **New story** = an item that *arrived* during the session: its id was never in any layout
///   this session received or displayed, and it is newer than the newest card displayed at the
///   last apply. Items revealed from under ``TodaySettings/maxCardsPerSection``, marked unread
///   again, or re-entering the window are not new. ``newStories`` lists arrivals still in the
///   latest layout and not displayed, in ``TodayLayout/orderedItemIDs`` order, for a gentle,
///   non-modal "N new stories" affordance; `nil` = show nothing.
/// - Reorder-only, removal-only, and cap-reveal updates are held silently: ``hasPendingChanges``
///   is true but ``newStories`` is `nil`. They apply on the next return to top.
/// - The latest layout is applied (pending, held ids and arrivals cleared) when the user accepts
///   (``acceptNewStories()``, e.g. taps the pill, then scroll to top) or returns to the top
///   (``didReturnToTop()``). A layout received while at the top, or while ``displayed`` is an
///   empty state, is applied immediately.
/// - Reader paging from Today builds `ReaderPagingContext` (AUR-34) from
///   `session.displayed.orderedItemIDs` (never the raw composer output), and after any apply calls
///   `refreshed(with: session.displayed.orderedItemIDs)` so the reader follows the shown order.
public struct TodayScrollSession: Equatable, Sendable {
  /// What the UI renders.
  public private(set) var displayed: TodayLayout
  /// Latest received layout not yet applied; `nil` when ``displayed`` is current.
  public private(set) var pending: TodayLayout?
  /// Every item id seen in a received or displayed layout this session.
  private var seenIDs: Set<String>
  /// Ids that arrived (see type docs) since the last apply.
  private var arrivedIDs: Set<String> = []
  /// Newest card date at the last apply; arrivals must be newer.
  private var watermark: Date?

  public init(initial: TodayLayout = TodayLayout(generatedAt: .distantPast, hero: nil, sections: [], emptyState: .noItems)) {
    self.displayed = initial
    self.seenIDs = Set(initial.orderedItemIDs)
    self.watermark = initial.allCards.map(\.date).max()
  }

  /// A received layout is waiting to be applied (it may carry no new stories).
  public var hasPendingChanges: Bool { pending != nil }

  /// Displayed items that are no longer in the latest layout ("removed upstream"); shown as read.
  public var heldItemIDs: Set<String> {
    guard let pending else { return [] }
    return Set(displayed.orderedItemIDs).subtracting(pending.orderedItemIDs)
  }

  /// Gentle affordance state; `nil` when nothing new arrived.
  public var newStories: TodayNewStoriesAffordance? {
    guard let pending else { return nil }
    let shown = Set(displayed.orderedItemIDs)
    let new = pending.orderedItemIDs.filter { arrivedIDs.contains($0) && !shown.contains($0) }
    return new.isEmpty ? nil : TodayNewStoriesAffordance(itemIDs: new)
  }

  /// Ingests a newly composed layout. `isAtTop`: the list is scrolled to (or near) its top.
  public mutating func receive(_ layout: TodayLayout, isAtTop: Bool) {
    if isAtTop || displayed.emptyState != nil {
      apply(layout)
      return
    }
    for card in layout.allCards where !seenIDs.contains(card.itemID) {
      if watermark.map({ card.date > $0 }) ?? true { arrivedIDs.insert(card.itemID) }
    }
    seenIDs.formUnion(layout.orderedItemIDs)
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
    arrivedIDs = []
    seenIDs.formUnion(layout.orderedItemIDs)
    watermark = layout.allCards.map(\.date).max()
  }

  /// Updates displayed content without touching structure (ids, order, sections, style).
  private mutating func refreshInPlace(from layout: TodayLayout) {
    var latest: [String: TodayCard] = [:]
    for card in layout.allCards where latest[card.itemID] == nil { latest[card.itemID] = card }
    func refreshed(_ card: TodayCard) -> TodayCard {
      guard var fresh = latest[card.itemID] else {
        var held = card
        held.isUnread = false
        return held
      }
      fresh.style = card.style
      return fresh
    }
    let hidden = Dictionary(layout.sections.map { ($0.id, $0.hiddenCount) }, uniquingKeysWith: { a, _ in a })
    displayed.hero = displayed.hero.map(refreshed)
    for i in displayed.sections.indices {
      displayed.sections[i].cards = displayed.sections[i].cards.map(refreshed)
      displayed.sections[i].hiddenCount = hidden[displayed.sections[i].id] ?? 0
    }
  }
}

/// Data for a "N new stories" pill. Presentation (copy, styling, placement) is up to the UI.
public struct TodayNewStoriesAffordance: Equatable, Sendable {
  /// New item ids in the latest layout's display order (hero first), deduped.
  public var itemIDs: [String]
  public var count: Int { itemIDs.count }

  public init(itemIDs: [String]) {
    self.itemIDs = itemIDs
  }
}
