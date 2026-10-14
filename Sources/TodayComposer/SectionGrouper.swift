import Foundation

/// Groups non-hero cards into ordered, capped sections.
struct SectionGrouper {
  var sectioning: TodaySectioning
  var bucketer: TodayTimeBucketer
  var feeds: [String: TodayFeed]
  var folders: [String: TodayFolder]

  func sections(for cards: [TodayCard], cap: Int?, perFeedCap: PerFeedCap? = nil) -> [TodaySection] {
    // Dictionary(grouping:) keeps each group's cards in their (newest-first) input order.
    let groups = Dictionary(grouping: cards, by: kind(for:))
      .sorted { TodaySectionOrdering.precedes($0.key, $1.key) }
      .map { (kind: $0.key, cards: $0.value) }
    return applyPerFeedCap(perFeedCap, to: groups)
      .map { kind, cards in
        let limit = cap.map { max(0, $0) } ?? cards.count
        return TodaySection(kind: kind, cards: Array(cards.prefix(limit)), hiddenCards: Array(cards.dropFirst(limit)))
      }
  }

  /// Keeps at most `perFeedCap` cards per feed in each section; the rest move to the next later
  /// section in the same lane (see ``lane(of:)``). The last section of
  /// a lane keeps whatever is left, so no card is dropped.
  private func applyPerFeedCap(
    _ perFeedCap: PerFeedCap?, to groups: [(kind: TodaySectionKind, cards: [TodayCard])]
  ) -> [(kind: TodaySectionKind, cards: [TodayCard])] {
    guard let perFeedCap else { return groups }
    var result = groups
    var carry: [TodaySectionKind?: [TodayCard]] = [:]
    var lastIndex: [TodaySectionKind?: Int] = [:]
    for index in result.indices {
      let lane = lane(of: result[index].kind)
      // Already newest first: a lane's sections run newest to oldest, so carried cards precede.
      let pool = carry[lane, default: []] + result[index].cards
      var perFeed: [String: Int] = [:]
      var kept: [TodayCard] = []
      var overflow: [TodayCard] = []
      for card in pool {
        let count = perFeed[card.feedID, default: 0] + 1
        perFeed[card.feedID] = count
        if count <= perFeedCap.value { kept.append(card) } else { overflow.append(card) }
      }
      result[index].cards = kept
      carry[lane] = overflow
      lastIndex[lane] = index
    }
    for (lane, rest) in carry where !rest.isEmpty {
      guard let index = lastIndex[lane] else { continue }
      result[index].cards = (result[index].cards + rest).sorted(by: TodayComposer.newestFirst)
    }
    return result
  }

  /// Overflow never crosses folders: `.both` lanes are folder groups, `.folder` sections are each
  /// their own lane (so overflow stays put), `.time` is one lane for the whole screen.
  private func lane(of kind: TodaySectionKind) -> TodaySectionKind? {
    switch kind {
    case .timeAndFolder(_, let folder): folder
    case .folder, .unfiled: kind
    case .time: nil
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
