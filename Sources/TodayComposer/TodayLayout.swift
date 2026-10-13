import Foundation

/// The composed Today screen: an optional hero, ordered sections of cards, and an empty-state
/// signal. Carries no copy, colors or view types, so any presentation (SwiftUI, widget, Phase 2
/// surfaces) can render it.
public struct TodayLayout: Equatable, Sendable {
  public var generatedAt: Date
  public var hero: TodayCard?
  public var sections: [TodaySection]
  /// Non-nil exactly when there is nothing to show (no hero and no sections).
  public var emptyState: TodayEmptyState?

  /// Hero (if any) followed by every visible section card, in display order.
  public var allCards: [TodayCard] {
    (hero.map { [$0] } ?? []) + sections.flatMap(\.cards)
  }
}

public enum TodayEmptyState: Equatable, Sendable {
  /// No subscriptions yet: onboarding / add-feed prompt.
  case noFeeds
  /// Feeds exist but nothing arrived within the window.
  case noItems
  /// Items exist in the window but all are read.
  case allCaughtUp
}

public struct TodaySection: Equatable, Sendable, Identifiable {
  public var kind: TodaySectionKind
  public var cards: [TodayCard]
  /// Cards dropped by ``TodaySettings/maxCardsPerSection``.
  public var hiddenCount: Int
  public var id: String { kind.id }
}

public enum TodayTimeBucket: String, Equatable, Sendable, CaseIterable {
  case lastHour
  case earlierToday
  case yesterday
  case older
}

public indirect enum TodaySectionKind: Equatable, Sendable {
  case time(TodayTimeBucket)
  case folder(id: String, name: String)
  case unfiled
  /// `.both` mode: a folder group (`.folder` / `.unfiled`) inside a time bucket.
  case timeAndFolder(TodayTimeBucket, TodaySectionKind)

  public var id: String {
    switch self {
    case .time(let b): "time:\(b.rawValue)"
    case .folder(let id, _): "folder:\(id)"
    case .unfiled: "unfiled"
    case .timeAndFolder(let b, let f): "time:\(b.rawValue)/\(f.id)"
    }
  }
}

public enum TodayCardStyle: String, Equatable, Sendable {
  case hero
  case standard
}

public struct TodayCard: Equatable, Sendable, Identifiable {
  public var itemID: String
  public var feedID: String
  public var title: String?
  public var summary: String?
  public var feedTitle: String?
  public var imageURL: String?
  /// Effective display/sort date (see ``TodayComposer``).
  public var date: Date
  public var isUnread: Bool
  public var style: TodayCardStyle
  public var id: String { itemID }
}
