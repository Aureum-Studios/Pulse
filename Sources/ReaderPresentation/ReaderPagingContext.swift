/// Where an article was opened from. Swipe next/prev in the reader pages within it (AUR-34).
///
/// Flat by design: one list plus at most one filter, so the same view always compares equal.
public struct ReaderPagingSource: Hashable, Sendable {
  public enum List: Hashable, Sendable {
    case today
    case feed(id: String)
    case folder(id: String)
    case starred
    case readLater
  }

  public var list: List
  /// Stable key of the filter applied on top of `list` (e.g. `"unread"`, or `"search:<query>"`),
  /// or `nil` for the unfiltered list. It only distinguishes sources; the caller does the
  /// filtering and passes the resulting IDs to ``ReaderPagingContext``.
  public var filter: String?

  public init(_ list: List, filter: String? = nil) {
    self.list = list
    self.filter = filter
  }

  public static let today = Self(.today)
  public static let starred = Self(.starred)
  public static let readLater = Self(.readLater)
  public static func feed(_ id: String) -> Self { Self(.feed(id: id)) }
  public static func folder(_ id: String) -> Self { Self(.folder(id: id)) }
}

/// An ordered snapshot of the source list plus the article currently shown in the reader.
///
/// Build it from exactly the IDs the list displayed (already sorted and filtered), so next/prev
/// follow list order and skip filtered-out items. The snapshot does not change when the shown
/// item stops matching the filter (e.g. it gets marked read under "Unread"); call
/// ``refreshed(with:)`` to adopt a new list while keeping the reader on its current item.
/// For Today, pass `session.displayed.orderedItemIDs` from the `TodayScrollSession` (what the
/// list actually shows: hero then visible section cards, deduped, first wins), never the raw
/// composer output, and call ``refreshed(with:)`` with it after each session apply (accepting new
/// stories or returning to top). Cards hidden by the per-section cap are not included, so paging
/// skips them.
/// Values are immutable; navigation returns a new context, or `nil` at an edge.
public struct ReaderPagingContext<ID: Hashable & Sendable>: Hashable, Sendable {
  public let source: ReaderPagingSource
  /// Source order, duplicates removed (first occurrence wins).
  public let orderedItemIDs: [ID]
  public let currentItemID: ID
  /// Index of the current item, or `nil` when it has left the list after a refresh.
  public let position: Int?
  /// Where the current item would sit when detached: neighbours are `[gap-1]` and `[gap]`.
  private let gap: Int

  public init?(source: ReaderPagingSource, orderedItemIDs: [ID], openedItemID: ID) {
    let ids = Self.deduplicated(orderedItemIDs)
    guard let index = ids.firstIndex(of: openedItemID) else { return nil }
    self.init(source: source, ids: ids, current: openedItemID, position: index, gap: index)
  }

  private init(source: ReaderPagingSource, ids: [ID], current: ID, position: Int?, gap: Int) {
    self.source = source
    self.orderedItemIDs = ids
    self.currentItemID = current
    self.position = position
    self.gap = gap
  }

  public var count: Int { orderedItemIDs.count }

  /// True when the current item has left the list after ``refreshed(with:)``.
  public var isDetached: Bool { position == nil }

  public var nextItemID: ID? {
    let index = position.map { $0 + 1 } ?? gap
    return orderedItemIDs.indices.contains(index) ? orderedItemIDs[index] : nil
  }

  public var previousItemID: ID? {
    let index = (position ?? gap) - 1
    return orderedItemIDs.indices.contains(index) ? orderedItemIDs[index] : nil
  }

  public var canGoNext: Bool { nextItemID != nil }
  public var canGoPrevious: Bool { previousItemID != nil }

  /// Context after swiping to the next item, or `nil` at the end of the list.
  public func advanced() -> Self? { nextItemID.flatMap(moving(to:)) }

  /// Context after swiping to the previous item, or `nil` at the start of the list.
  public func retreated() -> Self? { previousItemID.flatMap(moving(to:)) }

  /// Jump to another item in the same snapshot, or `nil` if it isn't in it.
  public func moving(to id: ID) -> Self? {
    guard let index = orderedItemIDs.firstIndex(of: id) else { return nil }
    return Self(source: source, ids: orderedItemIDs, current: id, position: index, gap: index)
  }

  /// Adopt a refreshed list for the same source. The reader keeps showing the current item.
  /// If it is no longer in the list, it stays anchored after the nearest earlier item that
  /// survived, so next/prev continue from where the reader was.
  public func refreshed(with newOrderedItemIDs: [ID]) -> Self {
    let ids = Self.deduplicated(newOrderedItemIDs)
    if let index = ids.firstIndex(of: currentItemID) {
      return Self(source: source, ids: ids, current: currentItemID, position: index, gap: index)
    }
    let oldBefore = orderedItemIDs[..<(position ?? gap)]
    let anchor = oldBefore.reversed().lazy.compactMap { ids.firstIndex(of: $0) }.first
    return Self(source: source, ids: ids, current: currentItemID, position: nil, gap: anchor.map { $0 + 1 } ?? 0)
  }

  private static func deduplicated(_ ids: [ID]) -> [ID] {
    var seen = Set<ID>()
    return ids.filter { seen.insert($0).inserted }
  }
}
