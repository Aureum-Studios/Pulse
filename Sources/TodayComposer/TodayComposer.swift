import Foundation

/// Pure Today layout function: library snapshot + settings + now → ``TodayLayout``.
///
/// Rules:
/// - **Effective date** = ``TodayItem/effectiveDate``: `min(published ?? updatedAt ?? firstSeenAt,
///   firstSeenAt)`, exactly SyncStore's `ReadState.coverageDate`.
/// - Candidates: items of a known feed whose effective date is `>= now - settings.effectiveWindow`
///   (inclusive; an invalid window falls back to the default), unread unless `includeRead`.
///   Sorted newest first, ties by id ascending.
/// - **Hero** (``pickHero(_:)``): the newest candidate with a usable http(s) `imageURL`; if no
///   candidate has one, a text-forward hero on the newest candidate overall. Not repeated in sections.
/// - Sections (empty sections omitted), ordered by ``TodaySectionOrdering``:
///   - `.time`: last hour (strictly < 1h) / earlier today / yesterday / this week (calendar week,
///     honouring `calendar.firstWeekday`) / older, by calendar day.
///   - `.folder`: folders by normalised, locale-aware name then id; unfiled last.
///   - `.both`: time buckets, each split by folder in the same order.
/// - Empty states: no feeds → `.noFeeds`; no in-window items → `.noItems`; all read → `.allCaughtUp`.
public struct TodayComposer: Sendable {
  public var clock: any TodayClock
  public var calendar: Calendar

  public init(clock: any TodayClock = SystemTodayClock(), calendar: Calendar = .current) {
    self.clock = clock
    self.calendar = calendar
  }

  public func compose(_ snapshot: TodayLibrarySnapshot, settings: TodaySettings) -> TodayLayout {
    Self.compose(snapshot, settings: settings, now: clock.now, calendar: calendar)
  }

  public static func compose(
    _ snapshot: TodayLibrarySnapshot, settings: TodaySettings, now: Date, calendar: Calendar
  ) -> TodayLayout {
    guard !snapshot.feeds.isEmpty else { return .empty(.noFeeds, at: now) }
    let feeds = Dictionary(snapshot.feeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    let inWindow = itemsInWindow(snapshot.items, feeds: feeds, cutoff: now.addingTimeInterval(-settings.effectiveWindow))
    guard !inWindow.isEmpty else { return .empty(.noItems, at: now) }

    let cards = inWindow
      .filter { settings.includeRead || $0.isUnread }
      .map { card(for: $0, feed: feeds[$0.feedID]) }
      .sorted(by: newestFirst)
    guard let (hero, rest) = pickHero(cards) else { return .empty(.allCaughtUp, at: now) }

    let grouper = SectionGrouper(
      sectioning: settings.sectioning,
      bucketer: TodayTimeBucketer(now: now, calendar: calendar),
      feeds: feeds,
      folders: Dictionary(snapshot.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
    let sections = grouper.sections(
      for: rest, cap: settings.maxCardsPerSection, perFeedCap: settings.maxCardsPerFeedPerSection)
    return TodayLayout(generatedAt: now, hero: hero, sections: sections, emptyState: nil)
  }

  // MARK: - Steps

  static func itemsInWindow(_ items: [TodayItem], feeds: [String: TodayFeed], cutoff: Date) -> [TodayItem] {
    items.filter { feeds[$0.feedID] != nil && $0.effectiveDate >= cutoff }
  }

  static func card(for item: TodayItem, feed: TodayFeed?) -> TodayCard {
    TodayCard(
      itemID: item.id, feedID: item.feedID, title: item.title, summary: item.summary,
      feedTitle: feed?.title, imageURL: item.imageURL, date: item.effectiveDate, firstSeenAt: item.firstSeenAt,
      isUnread: item.isUnread)
  }

  static func newestFirst(_ a: TodayCard, _ b: TodayCard) -> Bool {
    a.date != b.date ? a.date > b.date : a.itemID < b.itemID
  }

  /// Newest card with a usable image (``TodayCard/isTextOnly`` false), else the newest card (`cards` sorted newest first).
  /// Returns the hero (styled `.hero`) and the remaining cards in order; `nil` when empty.
  static func pickHero(_ cards: [TodayCard]) -> (hero: TodayCard, rest: [TodayCard])? {
    guard !cards.isEmpty else { return nil }
    let index = cards.firstIndex { !$0.isTextOnly } ?? cards.startIndex
    var rest = cards
    var hero = rest.remove(at: index)
    hero.style = .hero
    return (hero, rest)
  }
}

extension TodayLayout {
  static func empty(_ state: TodayEmptyState, at now: Date) -> TodayLayout {
    TodayLayout(generatedAt: now, hero: nil, sections: [], emptyState: state)
  }
}
