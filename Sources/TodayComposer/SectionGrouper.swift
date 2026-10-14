import Foundation

/// Groups non-hero cards into ordered, capped sections.
struct SectionGrouper {
  var sectioning: TodaySectioning
  var bucketer: TodayTimeBucketer
  var feeds: [String: TodayFeed]
  var folders: [String: TodayFolder]

  func sections(for cards: [TodayCard], cap: Int?) -> [TodaySection] {
    // Dictionary(grouping:) keeps each group's cards in their (newest-first) input order.
    Dictionary(grouping: cards, by: kind(for:))
      .sorted { TodaySectionOrdering.precedes($0.key, $1.key) }
      .map { kind, cards in
        let limit = cap.map { max(0, $0) } ?? cards.count
        return TodaySection(
          kind: kind, cards: Array(cards.prefix(limit)), hiddenCount: max(0, cards.count - limit),
          hiddenItemIDs: cards.dropFirst(limit).map(\.itemID))
      }
  }

  func kind(for card: TodayCard) -> TodaySectionKind {
    switch sectioning {
    case .time: .time(bucketer.bucket(for: card.date))
    case .folder: folderKind(for: card)
    case .both: .timeAndFolder(bucketer.bucket(for: card.date), folderKind(for: card))
    }
  }

  func folderKind(for card: TodayCard) -> TodaySectionKind {
    guard let id = feeds[card.feedID]?.folderID, let folder = folders[id] else { return .unfiled }
    return .folder(id: folder.id, name: folder.name)
  }
}
