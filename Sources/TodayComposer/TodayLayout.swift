import Foundation
import WebLink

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

  /// ``allCards`` with duplicate item ids removed (first occurrence wins). The one identity/order
  /// rule for Today: ``orderedItemIDs`` (``TodayScrollSession``, Today reader paging) and the widget
  /// snapshot (AUR-55) all derive from it. When there are cards the hero is first: the composer
  /// only produces sections when it picked a hero.
  public var orderedCards: [TodayCard] {
    var seen = Set<String>()
    return allCards.filter { seen.insert($0.itemID).inserted }
  }

  /// ``orderedCards`` item ids. ``TodayScrollSession`` and Today reader paging
  /// (`ReaderPagingContext`) use it.
  public var orderedItemIDs: [String] { orderedCards.map(\.itemID) }

  public init(generatedAt: Date, hero: TodayCard?, sections: [TodaySection], emptyState: TodayEmptyState? = nil) {
    self.generatedAt = generatedAt
    self.hero = hero
    self.sections = sections
    self.emptyState = emptyState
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
  /// Cards dropped by ``TodaySettings/maxCardsPerSection``, in section order (newest first).
  /// Carried (not only counted) so ``TodayScrollSession`` can announce arrivals in the overflow.
  public var hiddenCards: [TodayCard]
  /// Number of cards dropped by the cap; always `hiddenCards.count`.
  public var hiddenCount: Int { hiddenCards.count }
  public var id: String { kind.id }

  public init(kind: TodaySectionKind, cards: [TodayCard], hiddenCards: [TodayCard] = []) {
    self.kind = kind
    self.cards = cards
    self.hiddenCards = hiddenCards
  }
}

/// Recency bucket, declared in display order (newest first); `Comparable` follows that order.
public enum TodayTimeBucket: String, Equatable, Sendable, CaseIterable, Comparable {
  case lastHour
  case earlierToday
  case yesterday
  /// Earlier in the current calendar week (per the calendar's `firstWeekday`), excluding today
  /// and yesterday, which take precedence.
  case thisWeek
  case older

  private var rank: Int {
    switch self {
    case .lastHour: 0
    case .earlierToday: 1
    case .yesterday: 2
    case .thisWeek: 3
    case .older: 4
    }
  }

  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

public indirect enum TodaySectionKind: Hashable, Sendable {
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
  /// When this device first stored the item (``TodayItem/firstSeenAt``, i.e. SyncStore
  /// `Item.firstSeenAt`: the local insert time, set by the refresh pipeline or sync applier,
  /// never the publish date). Drives ``TodayScrollSession/newStories``. `nil` = unknown, never new.
  public var firstSeenAt: Date?
  public var isUnread: Bool
  public var style: TodayCardStyle
  public var id: String { itemID }

  public init(
    itemID: String, feedID: String, title: String? = nil, summary: String? = nil,
    feedTitle: String? = nil, imageURL: String? = nil, date: Date, firstSeenAt: Date? = nil, isUnread: Bool = true,
    style: TodayCardStyle = .standard
  ) {
    self.itemID = itemID
    self.feedID = feedID
    self.title = title
    self.summary = summary
    self.feedTitle = feedTitle
    self.imageURL = imageURL
    self.date = date
    self.firstSeenAt = firstSeenAt
    self.isUnread = isUnread
    self.style = style
  }
}

extension TodayCard {
  /// `true` when the card has no usable image (``WebURLPolicy/webURL(from:)``: trimmed http/https + host) and should render text-forward.
  /// Text-only cards are an intentional style, not a missing-image placeholder.
  public var isTextOnly: Bool { WebURLPolicy.webURL(from: imageURL) == nil }

  /// Source (feed) name to show on the card; `nil` when the feed has no non-blank title.
  public var sourceName: String? {
    let name = feedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return name.isEmpty ? nil : name
  }
}
