import Foundation
import PulseDeepLink
import WidgetBridge

/// The Today widget's sizes (AUR-56). Mirrors WidgetKit's `systemSmall` / `systemMedium` /
/// `systemLarge`, kept here so how many rows each size draws is plain logic, tested on Linux.
public enum TodayWidgetFamily: String, CaseIterable, Sendable {
  case small
  case medium
  case large

  /// Rows drawn under (medium: beside) the hero. Small is the hero alone: WidgetKit gives a small
  /// widget one tap target, so it can only open one article.
  public var rowLimit: Int {
    switch self {
    case .small: 0
    case .medium: 2
    case .large: TodayWidgetSnapshot.defaultCardLimit
    }
  }
}

/// One article as the widget draws it, with the deep link a tap opens.
public struct TodayWidgetRow: Equatable, Sendable, Identifiable {
  public var itemID: String
  public var feedID: String
  public var title: String
  public var source: String?
  public var date: Date
  /// A local file in the app group's Thumbnails folder, or nil (text-only). Never a remote URL.
  public var thumbnailURL: URL?
  /// ``ArticleDeepLink`` for this item.
  public var url: URL

  public var id: String { itemID }

  init(card: TodayWidgetCard, thumbnailURL: (String) -> URL?) {
    itemID = card.itemID
    feedID = card.feedID
    let title = card.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.title = title.isEmpty ? TodayWidgetCopy.untitled : title
    source = card.source
    date = card.date
    // Only a safe bare name is resolved, and only a file URL is kept: the widget never fetches.
    if let name = card.thumbnailFileName, TodayWidgetCard.isSafeThumbnailFileName(name),
      let file = thumbnailURL(name), file.isFileURL
    {
      self.thumbnailURL = file
    } else {
      self.thumbnailURL = nil
    }
    url = ArticleDeepLink(itemID: card.itemID, feedID: card.feedID).url
  }
}

/// What a Today widget of one size shows (AUR-56), composed from the app-group snapshot.
public struct TodayWidgetEntry: Equatable, Sendable {
  public enum Content: Equatable, Sendable {
    /// The hero (first card when the snapshot has no hero) and up to the family's row limit after it.
    case articles(hero: TodayWidgetRow, rows: [TodayWidgetRow])
    /// Nothing to show, and why, in copy that never asks to restart or relaunch Pulse.
    case empty(message: String)
  }

  /// WidgetKit's entry date: the snapshot's, or `now` with no snapshot.
  public var date: Date
  public var family: TodayWidgetFamily
  public var content: Content
  /// True only for ``sample(family:now:)`` content, whose links must not be presented as real
  /// articles. Stored explicitly, so a real card whose feed id happens to be "sample" is not one.
  public private(set) var isSample: Bool

  /// - Parameters:
  ///   - snapshot: the app-group snapshot, or nil when the app hasn't written one (or it's unreadable).
  ///   - thumbnailURL: maps a snapshot thumbnail file name to its local file, nil when it's missing.
  public init(
    snapshot: TodayWidgetSnapshot?, family: TodayWidgetFamily, now: Date = Date(),
    thumbnailURL: (String) -> URL?
  ) {
    self.family = family
    date = snapshot?.generatedAt ?? now
    isSample = false
    guard let snapshot, snapshot.version == TodayWidgetSnapshot.currentVersion else {
      content = .empty(message: TodayWidgetCopy.noSnapshot)
      return
    }
    let cards = snapshot.cards
    let heroCard: TodayWidgetCard
    if let hero = snapshot.hero {
      heroCard = hero
    } else if let first = cards.first {
      heroCard = first
    } else {
      content = .empty(message: TodayWidgetCopy.message(for: snapshot.emptyState ?? .noItems))
      return
    }
    // One row per item: the hero is never repeated, and duplicate item ids keep their first card,
    // so SwiftUI's ForEach (id == itemID) never sees the same id twice. Deduplicate before the
    // row limit so a duplicate doesn't take a slot from a later distinct card.
    let rows = Self.uniqueCards(cards, excluding: heroCard.itemID)
    content = .articles(
      hero: TodayWidgetRow(card: heroCard, thumbnailURL: thumbnailURL),
      rows: rows.prefix(family.rowLimit).map { TodayWidgetRow(card: $0, thumbnailURL: thumbnailURL) })
  }

  /// `cards` without the hero and without later repeats of an `itemID`, in first-seen order.
  static func uniqueCards(_ cards: [TodayWidgetCard], excluding heroID: String) -> [TodayWidgetCard] {
    var seen: Set<String> = [heroID]
    return cards.filter { seen.insert($0.itemID).inserted }
  }

  /// Where a tap on the widget outside any row goes (WidgetKit's `widgetURL`): the hero's article,
  /// or nil (opens Pulse) when empty. It's the only target a small widget has.
  public var widgetURL: URL? {
    if case .articles(let hero, _) = content { hero.url } else { nil }
  }

  /// Gallery preview and placeholder content. Built in memory only: nothing reads or writes the
  /// app group, so a preview can never show or overwrite real data.
  public static func sample(family: TodayWidgetFamily, now: Date = Date()) -> TodayWidgetEntry {
    let cards = TodayWidgetCopy.sampleTitles.enumerated().map { index, title in
      TodayWidgetCard(
        itemID: "sample-\(index)", feedID: "sample", title: title, source: TodayWidgetCopy.sampleSource,
        date: now.addingTimeInterval(TimeInterval(-1_800 * (index + 1))))
    }
    let snapshot = TodayWidgetSnapshot(generatedAt: now, hero: cards.first, cards: Array(cards.dropFirst()))
    var entry = TodayWidgetEntry(snapshot: snapshot, family: family, now: now) { _ in nil }
    entry.isSample = true
    return entry
  }
}
