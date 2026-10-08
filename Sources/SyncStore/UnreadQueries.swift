import Foundation
import SwiftData

/// Unread filters and counts that respect explicit ``ItemState`` and mark-all-read watermarks.
/// Unread = not effectively read (see ``ReadState``) and not hidden.
public enum UnreadQueries {
  /// Pure filter over already-loaded items and states.
  public static func unreadItems(
    _ items: [Item],
    statesByItemID: [String: ItemState],
    globalWatermark: Date?
  ) -> [Item] {
    items.filter {
      ReadState.isUnread($0, state: statesByItemID[$0.id], globalWatermark: globalWatermark)
    }
  }

  @MainActor
  public static func unreadItems(in feed: Feed, context: ModelContext) throws -> [Item] {
    let items = feed.items
    return unreadItems(
      items,
      statesByItemID: try states(for: items.map(\.id), in: context),
      globalWatermark: try globalWatermark(in: context)
    )
  }

  @MainActor
  public static func unreadCount(in feed: Feed, context: ModelContext) throws -> Int {
    try unreadItems(in: feed, context: context).count
  }

  /// Unread items across every feed.
  @MainActor
  public static func unreadItems(in context: ModelContext) throws -> [Item] {
    let items = try context.fetch(FetchDescriptor<Item>())
    let states = try context.fetch(FetchDescriptor<ItemState>())
    return unreadItems(
      items,
      statesByItemID: Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first }),
      globalWatermark: try globalWatermark(in: context)
    )
  }

  @MainActor
  public static func unreadCount(in context: ModelContext) throws -> Int {
    try unreadItems(in: context).count
  }

  // MARK: - Private

  /// Reads the global watermark without inserting a Settings row.
  @MainActor
  private static func globalWatermark(in context: ModelContext) throws -> Date? {
    let singletonID = Settings.singletonID
    var descriptor = FetchDescriptor<Settings>(predicate: #Predicate { $0.id == singletonID })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first?.globalMarkAllReadBefore
  }

  @MainActor
  private static func states(for itemIDs: [String], in context: ModelContext) throws -> [String: ItemState] {
    guard !itemIDs.isEmpty else { return [:] }
    let descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { itemIDs.contains($0.itemID) })
    let states = try context.fetch(descriptor)
    return Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
  }
}
