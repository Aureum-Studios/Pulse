import Foundation

/// Pure Today layout function: library snapshot + settings + now → ``TodayLayout``.
///
/// Rules:
/// - **Effective date** = `min(published ?? firstSeenAt, firstSeenAt)`, so undated items use
///   arrival time and future-dated items clamp to it (same policy as SyncStore's `ReadState`).
/// - Candidates: items of a known feed, within `settings.window` of `now`, unread unless
///   `includeRead`. Sorted newest first, ties by id ascending (deterministic).
/// - **Hero**: newest candidate with an image, else the newest candidate. Not repeated in sections.
/// - Sections (empty sections omitted):
///   - `.time`: last hour / earlier today / yesterday / older (calendar days in `calendar`).
///   - `.folder`: folders by name (case-insensitive, then id), unfiled last.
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
    func layout(_ empty: TodayEmptyState) -> TodayLayout {
      TodayLayout(generatedAt: now, hero: nil, sections: [], emptyState: empty)
    }
    guard !snapshot.feeds.isEmpty else { return layout(.noFeeds) }

    let feedsByID = Dictionary(snapshot.feeds.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let foldersByID = Dictionary(snapshot.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let cutoff = now.addingTimeInterval(-settings.window)

    let inWindow: [(TodayItem, Date)] = snapshot.items.compactMap { item in
      guard feedsByID[item.feedID] != nil else { return nil }
      let date = min(item.published ?? item.firstSeenAt, item.firstSeenAt)
      return date >= cutoff ? (item, date) : nil
    }
    guard !inWindow.isEmpty else { return layout(.noItems) }

    let cards = inWindow
      .filter { settings.includeRead || $0.0.isUnread }
      .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
      .map { item, date in
        TodayCard(
          itemID: item.id, feedID: item.feedID, title: item.title, summary: item.summary,
          feedTitle: feedsByID[item.feedID]?.title, imageURL: item.imageURL, date: date,
          isUnread: item.isUnread, style: .standard)
      }
    guard !cards.isEmpty else { return layout(.allCaughtUp) }

    let heroIndex = cards.firstIndex { !($0.imageURL ?? "").isEmpty } ?? 0
    var hero = cards[heroIndex]
    hero.style = .hero
    var rest = cards
    rest.remove(at: heroIndex)

    func folderKind(_ card: TodayCard) -> TodaySectionKind {
      if let fid = feedsByID[card.feedID]?.folderID, let folder = foldersByID[fid] {
        return .folder(id: folder.id, name: folder.name)
      }
      return .unfiled
    }
    func bucket(_ card: TodayCard) -> TodayTimeBucket {
      if now.timeIntervalSince(card.date) < 3600 { return .lastHour }
      if calendar.isDate(card.date, inSameDayAs: now) { return .earlierToday }
      if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(card.date, inSameDayAs: y) {
        return .yesterday
      }
      return .older
    }
    func folderOrder(_ k: TodaySectionKind) -> (Int, String, String) {
      if case .folder(let id, let name) = k { return (0, name.lowercased(), id) }
      return (1, "", "")
    }
    func bucketOrder(_ b: TodayTimeBucket) -> Int { TodayTimeBucket.allCases.firstIndex(of: b)! }
    func order(_ k: TodaySectionKind) -> (Int, Int, String, String) {
      switch k {
      case .time(let b): return (bucketOrder(b), 0, "", "")
      case .timeAndFolder(let b, let f): let o = folderOrder(f); return (bucketOrder(b), o.0, o.1, o.2)
      default: let o = folderOrder(k); return (0, o.0, o.1, o.2)
      }
    }

    var groups: [(TodaySectionKind, [TodayCard])] = []
    for card in rest {
      let kind: TodaySectionKind = switch settings.sectioning {
      case .time: .time(bucket(card))
      case .folder: folderKind(card)
      case .both: .timeAndFolder(bucket(card), folderKind(card))
      }
      if let i = groups.firstIndex(where: { $0.0 == kind }) { groups[i].1.append(card) }
      else { groups.append((kind, [card])) }
    }
    let sections = groups
      .sorted { order($0.0) < order($1.0) }
      .map { kind, cards in
        let cap = settings.maxCardsPerSection.map { max(0, $0) } ?? cards.count
        return TodaySection(kind: kind, cards: Array(cards.prefix(cap)), hiddenCount: max(0, cards.count - cap))
      }
    return TodayLayout(generatedAt: now, hero: hero, sections: sections, emptyState: nil)
  }
}
