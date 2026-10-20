import Foundation
import TodayComposer
import WebLink

/// What the Today widget renders (AUR-55): a compact, Codable copy of the Today layout's hero and
/// first cards, written to the app group after each refresh. The widget extension only reads it;
/// it never fetches feeds or opens the library (story 115).
///
/// Compact on purpose: no summaries, HTML, sections or hidden cards. Each card carries its item
/// and feed ids, so a tap can deep-link into the article (AUR-56).
public struct TodayWidgetSnapshot: Codable, Equatable, Sendable {
  /// Bumped on any incompatible change to the stored shape; a reader skips other versions.
  public static let currentVersion = 1
  /// Cards kept after the hero. A large widget shows the hero and up to five rows; medium and
  /// small take a prefix. The widget's own layout decides how many it actually draws.
  public static let defaultCardLimit = 5

  public var version: Int
  /// When the bridge composed this snapshot (the composer's `now`).
  public var generatedAt: Date
  public var hero: TodayWidgetCard?
  /// Cards after the hero, in Today's display order, at most the bridge's card limit.
  public var cards: [TodayWidgetCard]
  /// Non-nil exactly when Today has nothing to show, so the widget can say why.
  public var emptyState: TodayWidgetEmptyState?

  public init(
    version: Int = TodayWidgetSnapshot.currentVersion, generatedAt: Date, hero: TodayWidgetCard?,
    cards: [TodayWidgetCard], emptyState: TodayWidgetEmptyState? = nil
  ) {
    self.version = version
    self.generatedAt = generatedAt
    self.hero = hero
    self.cards = cards
    self.emptyState = emptyState
  }

  /// The hero plus the first `cardLimit` other cards of `layout`, in display order
  /// (``TodayLayout/orderedItemIDs``: duplicates dropped, first wins). Cards a section cap hid
  /// are not included. A negative limit is treated as 0.
  public init(layout: TodayLayout, cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit) {
    var seen = Set<String>()
    let ordered = layout.allCards.filter { seen.insert($0.itemID).inserted }
    let hero = layout.hero.map(TodayWidgetCard.init(card:))
    let rest = ordered.dropFirst(layout.hero == nil ? 0 : 1).prefix(max(0, cardLimit))
    self.init(
      generatedAt: layout.generatedAt,
      hero: hero,
      cards: rest.map(TodayWidgetCard.init(card:)),
      emptyState: layout.emptyState.map(TodayWidgetEmptyState.init))
  }

  /// Item ids in widget order: hero first, then cards.
  public var itemIDs: [String] { (hero.map { [$0.itemID] } ?? []) + cards.map(\.itemID) }
}

/// One article in the widget. Only what a widget row draws, plus the ids a deep link needs.
public struct TodayWidgetCard: Codable, Equatable, Sendable, Identifiable {
  /// SyncStore `Item.id`; the deep-link target.
  public var itemID: String
  /// SyncStore `Feed.normalizedURL`.
  public var feedID: String
  public var title: String?
  /// Feed name to show (``TodayCard/sourceName``: trimmed, nil when blank).
  public var source: String?
  /// A usable http(s) image URL, or nil for a text-forward card (``TodayCard/isTextOnly``).
  public var imageURL: String?
  /// Today's effective date for the item (``TodayCard/date``).
  public var date: Date

  public var id: String { itemID }

  public init(
    itemID: String, feedID: String, title: String? = nil, source: String? = nil,
    imageURL: String? = nil, date: Date
  ) {
    self.itemID = itemID
    self.feedID = feedID
    self.title = title
    self.source = source
    self.imageURL = imageURL
    self.date = date
  }

  public init(card: TodayCard) {
    self.init(
      itemID: card.itemID, feedID: card.feedID, title: card.title, source: card.sourceName,
      imageURL: WebURLPolicy.webURL(from: card.imageURL)?.absoluteString, date: card.date)
  }
}

/// ``TodayEmptyState`` in a stable, Codable form (raw values are part of the stored format).
public enum TodayWidgetEmptyState: String, Codable, Equatable, Sendable, CaseIterable {
  case noFeeds
  case noItems
  case allCaughtUp

  public init(_ state: TodayEmptyState) {
    switch state {
    case .noFeeds: self = .noFeeds
    case .noItems: self = .noItems
    case .allCaughtUp: self = .allCaughtUp
    }
  }
}
