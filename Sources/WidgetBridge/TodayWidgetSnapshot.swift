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

  /// The hero plus the next `cardLimit` cards of ``TodayLayout/orderedCards`` (Today's one order
  /// rule: display order, duplicates dropped, hero first whenever there are cards). Cards a section
  /// cap hid are not included. A negative limit is treated as 0.
  public init(layout: TodayLayout, cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit) {
    self.init(
      generatedAt: layout.generatedAt,
      hero: layout.hero.map(TodayWidgetCard.init(card:)),
      cards: layout.orderedCards.dropFirst().prefix(max(0, cardLimit)).map(TodayWidgetCard.init(card:)),
      emptyState: layout.emptyState.map(TodayWidgetEmptyState.init))
  }

  /// Everything but ``generatedAt``: two snapshots with the same content draw the same widget.
  func hasSameContent(as other: TodayWidgetSnapshot) -> Bool {
    version == other.version && hero == other.hero && cards == other.cards && emptyState == other.emptyState
  }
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
  /// A usable http(s) image URL (``TodayCard/isTextOnly`` false) without any user name or
  /// password, or nil for a text-forward card.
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
      imageURL: Self.shareableImageURL(card.imageURL), date: card.date)
  }

  /// ``WebURLPolicy``'s web URL with credentials removed, so they never reach the shared file.
  static func shareableImageURL(_ raw: String?) -> String? {
    guard let url = WebURLPolicy.webURL(from: raw) else { return nil }
    guard url.user != nil || url.password != nil,
      var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return url.absoluteString }
    components.user = nil
    components.password = nil
    return components.url?.absoluteString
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
