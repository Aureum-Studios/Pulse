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
///   - Each section's ``TodaySection/hiddenCards`` (and so `hiddenCount`) is the latest layout's
///     for that section id, or empty if the section is gone upstream.
/// - **New story** = an item that *arrived* after the last apply: its ``TodayCard/firstSeenAt``
///   (the device-local time the item was first stored, never its publish date) is strictly after
///   ``appliedAt``, the `generatedAt` of the layout last applied. Visible cards and capped
///   ``TodaySection/hiddenCards`` both count. So backdated items and items from a newly added feed
///   get the pill; items revealed from under the cap, re-unread, or back in the window do not
///   (they arrived earlier). The session stores only that one cutoff, so its state does not grow,
///   and the rule depends only on persisted item data, so it means the same after a relaunch.
/// - ``newStories`` lists those arrivals that are in the latest layout and not displayed, in
///   ``TodayLayout/orderedItemIDs`` order then capped cards, deduped, for a gentle, non-modal
///   "N new stories" affordance; `nil` = show nothing.
/// - Limitations: a card with `firstSeenAt == nil` is never announced. The cutoff is the
///   composer's clock; on relaunch the first layout is applied immediately (empty-state path),
///   so items that arrived while the app was closed don't raise the pill. A device clock that
///   moved backwards can make an already-seen item look new, or hide a real arrival.
/// - Reorder-only, removal-only, and cap-reveal updates are held silently: ``hasPendingChanges``
///   is true but ``newStories`` is `nil`. They apply on the next return to top.
/// - The latest layout is applied (pending and held ids cleared, cutoff moved to its
///   `generatedAt`) when the user accepts (``acceptNewStories()``, e.g. taps the pill, then scroll
///   to top) or returns to the top (``didReturnToTop()``). A layout received while at the top, or
///   while ``displayed`` is an empty state, is applied immediately.
/// - Reader paging from Today builds `ReaderPagingContext` (AUR-34) from
///   `session.displayed.orderedItemIDs` (never the raw composer output), and after any apply calls
///   `refreshed(with: session.displayed.orderedItemIDs)` so the reader follows the shown order.
public struct TodayScrollSession: Equatable, Sendable {
  /// What the UI renders.
  public private(set) var displayed: TodayLayout
  /// Latest received layout not yet applied; `nil` when ``displayed`` is current.
  public private(set) var pending: TodayLayout?
  /// Arrival cutoff: `generatedAt` of the last applied layout.
  public private(set) var appliedAt: Date

  public init(initial: TodayLayout = TodayLayout(generatedAt: .distantPast, hero: nil, sections: [], emptyState: .noItems)) {
    self.displayed = initial
    self.appliedAt = initial.generatedAt
  }

  /// A received layout is waiting to be applied (it may carry no new stories).
  public var hasPendingChanges: Bool { pending != nil }

  /// Displayed items that are no longer in the latest layout ("removed upstream"); shown as read.
  public var heldItemIDs: Set<String> {
    guard let pending else { return [] }
    return Set(displayed.orderedItemIDs).subtracting(pending.orderedItemIDs)
  }

  /// Gentle affordance state; `nil` when nothing arrived since the last apply.
  public var newStories: TodayNewStoriesAffordance? {
    guard let pending else { return nil }
    // Not dead: with clock skew a displayed card can have firstSeenAt after the cutoff; it is
    // already on screen, so it is not announced.
    let shown = Set(displayed.orderedItemIDs)
    var seen = Set<String>()
    let new = (pending.allCards + pending.sections.flatMap(\.hiddenCards))
      .filter { card in
        guard let first = card.firstSeenAt, first > appliedAt, !shown.contains(card.itemID) else { return false }
        return seen.insert(card.itemID).inserted
      }
      .map(\.itemID)
    return new.isEmpty ? nil : TodayNewStoriesAffordance(itemIDs: new)
  }

  /// Ingests a newly composed layout. `isAtTop`: the list is scrolled to (or near) its top.
  public mutating func receive(_ layout: TodayLayout, isAtTop: Bool) {
    if isAtTop || displayed.emptyState != nil {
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
    appliedAt = layout.generatedAt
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
    let latestSections = Dictionary(layout.sections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    displayed.hero = displayed.hero.map(refreshed)
    for i in displayed.sections.indices {
      displayed.sections[i].cards = displayed.sections[i].cards.map(refreshed)
      displayed.sections[i].hiddenCards = latestSections[displayed.sections[i].id]?.hiddenCards ?? []
    }
  }
}

/// Data for a "N new stories" pill. Presentation (copy, styling, placement) is up to the UI.
public struct TodayNewStoriesAffordance: Equatable, Sendable {
  /// New item ids in the latest layout's display order (hero first, then capped cards), deduped.
  public var itemIDs: [String]
  public var count: Int { itemIDs.count }

  public init(itemIDs: [String]) {
    self.itemIDs = itemIDs
  }
}
