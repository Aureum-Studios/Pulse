import Foundation
import SwiftData
import SyncStore

/// The two Saved lists (stories 58–62). Starred and Read Later are independent flags on
/// `ItemState`, so an item can be in either list, both, or neither.
public enum SavedList: Hashable, Sendable, CaseIterable {
  case starred, readLater
}

/// One row of a Saved list.
public struct SavedRow: Identifiable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var sourceName: String?
  public var isRead: Bool
}

/// Saved-list and per-item lookups. Nonisolated; call on the context's own actor.
public enum SavedQueries {
  /// Items in `list`, most recently starred / saved first. States whose item is not stored
  /// (synced state ahead of its content) are left out.
  public static func rows(_ list: SavedList, in context: ModelContext) throws -> [SavedRow] {
    let descriptor: FetchDescriptor<ItemState> =
      switch list {
      case .starred:
        FetchDescriptor(predicate: #Predicate { $0.isStarred })
      case .readLater:
        FetchDescriptor(predicate: #Predicate { $0.isSavedForLater })
      }
    let states = try context.fetch(descriptor).sorted { lhs, rhs in
      let l = keptAt(lhs, list), r = keptAt(rhs, list)
      return l == r ? lhs.itemID < rhs.itemID : l > r
    }
    guard !states.isEmpty else { return [] }
    let ids = states.map(\.itemID)
    let items = try context.fetch(FetchDescriptor<Item>(predicate: #Predicate { ids.contains($0.id) }))
    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let settings = try SyncStoreSchema.existingSettings(in: context)
    return states.compactMap { state in
      guard let item = byID[state.itemID] else { return nil }
      return SavedRow(
        id: item.id, title: item.title ?? item.link ?? item.id,
        sourceName: item.feed?.customTitle ?? item.feed?.title,
        isRead: ReadState.isRead(item, state: state, settings: settings))
    }
  }

  static func item(_ id: String, in context: ModelContext) throws -> Item? {
    var descriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  static func state(_ itemID: String, in context: ModelContext) throws -> ItemState? {
    var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  /// The item's state row, inserted when the item has none yet.
  static func stateForWriting(_ itemID: String, in context: ModelContext) throws -> ItemState {
    if let existing = try state(itemID, in: context) { return existing }
    let created = ItemState(itemID: itemID)
    context.insert(created)
    return created
  }

  /// Saves; a failed save rolls back so no half-applied change waits for a later save.
  static func save(_ context: ModelContext) throws {
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }

  private static func keptAt(_ state: ItemState, _ list: SavedList) -> Date {
    switch list {
    case .starred: state.starredChangedAt ?? .distantPast
    case .readLater: state.savedForLaterChangedAt ?? .distantPast
    }
  }
}
