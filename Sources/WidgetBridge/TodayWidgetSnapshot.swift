import Foundation
import TodayComposer
import WebLink

/// What the Today widget renders (AUR-55): a compact, Codable copy of the Today layout's hero and
/// first cards, written to the app group after each refresh. The widget extension only reads it;
/// it never fetches feeds or opens the library (story 115).
///
/// Compact on purpose: no summaries, HTML, sections or hidden cards. Each card carries its item
/// and feed ids, so a tap can deep-link into the article (AUR-56), and at most a local thumbnail
/// file name (no URLs). Format version 1 includes `thumbnailFileName`.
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
  /// rule: display order, duplicates dropped). The hero is taken out by item id, so a layout
  /// without a hero keeps its first card. Cards a section cap hid are not included. A negative
  /// limit is treated as 0. `thumbnails` maps item ids to local thumbnail file names (see
  /// ``thumbnailSources(layout:cardLimit:)`` and ``FileThumbnailStore``); a card without one is
  /// text-only.
  public init(
    layout: TodayLayout, cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit, thumbnails: [String: String] = [:]
  ) {
    func card(_ card: TodayCard) -> TodayWidgetCard {
      TodayWidgetCard(card: card, thumbnailFileName: thumbnails[card.itemID])
    }
    self.init(
      generatedAt: layout.generatedAt,
      hero: layout.hero.map(card),
      cards: Self.keptCards(layout, cardLimit: cardLimit).map(card),
      emptyState: layout.emptyState.map(TodayWidgetEmptyState.init))
  }

  /// Everything but ``generatedAt``: two snapshots with the same content draw the same widget.
  /// Compares the whole value, so a field added later counts without touching this.
  func hasSameContent(as other: TodayWidgetSnapshot) -> Bool {
    var same = other
    same.generatedAt = generatedAt
    return self == same
  }

  /// One image to download for the snapshot: the card's item id and its web URL.
  public struct ThumbnailSource: Equatable, Sendable {
    public var itemID: String
    public var url: URL
  }

  /// The images the snapshot built from `layout` can show: the hero's and the kept cards', in
  /// that order, for cards with a usable web image (``thumbnailSourceURL(_:)``).
  public static func thumbnailSources(layout: TodayLayout, cardLimit: Int = defaultCardLimit) -> [ThumbnailSource] {
    ([layout.hero].compactMap { $0 } + keptCards(layout, cardLimit: cardLimit)).compactMap { card in
      thumbnailSourceURL(card.imageURL).map { ThumbnailSource(itemID: card.itemID, url: $0) }
    }
  }

  /// ``WebURLPolicy``'s http(s) URL with any user name or password removed, so a thumbnail is
  /// never fetched with credentials; nil for anything else (data:, file:, javascript:, ...).
  public static func thumbnailSourceURL(_ raw: String?) -> URL? {
    guard let url = WebURLPolicy.webURL(from: raw) else { return nil }
    guard url.user != nil || url.password != nil,
      var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return url }
    components.user = nil
    components.password = nil
    return components.url
  }

  private static func keptCards(_ layout: TodayLayout, cardLimit: Int) -> ArraySlice<TodayCard> {
    layout.orderedCards.filter { $0.itemID != layout.hero?.itemID }.prefix(max(0, cardLimit))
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
  /// The card's thumbnail: a bare file name in the app group's `Thumbnails` folder
  /// (``FileThumbnailStore``), never a URL, so the widget never touches the network. Nil for a
  /// text-only card. Only names passing ``isSafeThumbnailFileName(_:)`` are written or read.
  public var thumbnailFileName: String?
  /// Today's effective date for the item (``TodayCard/date``).
  public var date: Date

  public var id: String { itemID }

  public init(
    itemID: String, feedID: String, title: String? = nil, source: String? = nil,
    thumbnailFileName: String? = nil, date: Date
  ) {
    self.itemID = itemID
    self.feedID = feedID
    self.title = title
    self.source = source
    self.thumbnailFileName = thumbnailFileName
    self.date = date
  }

  public init(card: TodayCard, thumbnailFileName: String? = nil) {
    self.init(
      itemID: card.itemID, feedID: card.feedID, title: card.title, source: card.sourceName,
      thumbnailFileName: thumbnailFileName, date: card.date)
  }

  /// A bare file name: non-empty, not `.` / `..` or any name starting with `..`, no path
  /// separators (`/`, `\\`) and no control characters, so it can't leave the Thumbnails folder.
  public static func isSafeThumbnailFileName(_ name: String) -> Bool {
    !name.isEmpty && name != "." && !name.hasPrefix("..")
      && !name.contains("/") && !name.contains("\\")
      && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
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
