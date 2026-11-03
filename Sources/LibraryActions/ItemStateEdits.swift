import Foundation
import ItemActions
import SwiftData
import SyncStore

/// The lists' `ItemStateMutating` (AUR-52). Read and hide go through AUR-55's `LibraryMutations`,
/// the app's one write path for them (save, roll back on failure, then tell `libraryChanges` so
/// the Today widget updates); this type adds no second path for those flags.
///
/// `LibraryMutations` has no star or save-for-later, so those are edited here with the same rules:
/// fetch or create the item's `ItemState`, set the flag with the action time as its sync stamp,
/// save; a failed save rolls back so the library is unchanged. Use the same context as
/// `mutations` (the app's main context). Sync and badge follow-up is the list's `didChange`.
@MainActor
public final class ItemStateEdits: ItemStateMutating {
  private let mutations: LibraryMutations
  private let context: ModelContext

  public init(mutations: LibraryMutations, context: ModelContext) {
    self.mutations = mutations
    self.context = context
  }

  public func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    try await mutations.setRead(read, itemID: itemID, at: date)
  }

  public func setHidden(_ hidden: Bool, itemID: String, at date: Date) async throws {
    try await mutations.setHidden(hidden, itemID: itemID, at: date)
  }

  public func setStarred(_ starred: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markStarred(starred, at: date) }
  }

  public func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markSavedForLater(saved, at: date) }
  }

  private func edit(_ itemID: String, _ change: (ItemState) -> Void) throws {
    do {
      var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
      descriptor.fetchLimit = 1
      let state: ItemState
      if let existing = try context.fetch(descriptor).first {
        state = existing
      } else {
        state = ItemState(itemID: itemID)
        context.insert(state)
      }
      change(state)
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }
}
