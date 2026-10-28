import Foundation
import ItemActions
import SwiftData
import SyncStore

/// Interim `ItemStateMutating` over SyncStore (AUR-52) until `LibraryMutations` (AUR-55, not on
/// main yet) is the one write path for item state. Mirrors its rules: fetch or create the item's
/// `ItemState`, set the flag with the action time as its sync stamp, save; a failed save rolls back
/// so the library is unchanged. Sync and badge follow-up is the list's `didChange`, once per action.
///
/// When AUR-55 lands with `setStarred` / `setSavedForLater`, replace this with
/// `extension LibraryMutations: ItemStateMutating {}` and delete this file.
@MainActor
public final class ItemStateEdits: ItemStateMutating {
  private let context: ModelContext

  public init(context: ModelContext) {
    self.context = context
  }

  public func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markRead(read, at: date) }
  }

  public func setStarred(_ starred: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markStarred(starred, at: date) }
  }

  public func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markSavedForLater(saved, at: date) }
  }

  public func setHidden(_ hidden: Bool, itemID: String, at date: Date) async throws {
    try edit(itemID) { $0.markHidden(hidden, at: date) }
  }

  private func edit(_ itemID: String, _ change: (ItemState) -> Void) throws {
    do {
      let descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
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
