import Foundation
import SwiftData

/// Unread filters and counts that respect explicit ``ItemState`` and the mark-all-read
/// watermarks. Unread means not effectively read (see ``ReadState``) and not hidden.
///
/// Every member is nonisolated, so these can be called from the main actor or from a
/// `@ModelActor` (for example, to update the badge after a background refresh). Call them on
/// the context's own actor. The context helpers never insert a Settings row.
public enum UnreadQueries {
  /// Pure filter over items and states that are already loaded. `settings` supplies the global
  /// watermark (pass the singleton row, or `nil` if none exists).
  public static func unreadItems(
    _ items: [Item],
    statesByItemID: [String: ItemState],
    settings: Settings?
  ) -> [Item] {
    items.filter {
      ReadState.isUnread($0, state: statesByItemID[$0.id], settings: settings)
    }
  }

  public static func unreadItems(in feed: Feed, context: ModelContext) throws -> [Item] {
    let items = feed.items
    return unreadItems(
      items,
      statesByItemID: try states(for: items.map(\.id), in: context),
      settings: try SyncStoreSchema.existingSettings(in: context)
    )
  }

  public static func unreadCount(in feed: Feed, context: ModelContext) throws -> Int {
    try unreadItems(in: feed, context: context).count
  }

  /// Unread items across every feed.
  public static func unreadItems(in context: ModelContext) throws -> [Item] {
    let items = try context.fetch(FetchDescriptor<Item>())
    let states = try context.fetch(FetchDescriptor<ItemState>())
    return unreadItems(
      items,
      statesByItemID: Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first }),
      settings: try SyncStoreSchema.existingSettings(in: context)
    )
  }

  public static func unreadCount(in context: ModelContext) throws -> Int {
    try unreadItems(in: context).count
  }

  // MARK: - Private

  private static func states(for itemIDs: [String], in context: ModelContext) throws -> [String: ItemState] {
    guard !itemIDs.isEmpty else { return [:] }
    let descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { itemIDs.contains($0.itemID) })
    let states = try context.fetch(descriptor)
    return Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
  }
}
