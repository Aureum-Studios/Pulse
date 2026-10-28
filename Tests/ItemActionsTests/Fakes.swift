import Foundation
@testable import ItemActions

/// Records every edit the list asks for, in order, and can be told to fail.
@MainActor
final class RecordingMutations: ItemStateMutating {
  enum Edit: Equatable {
    case read(Bool, String)
    case starred(Bool, String)
    case saved(Bool, String)
    case hidden(Bool, String)
  }

  struct Failure: Error {}

  private(set) var edits: [Edit] = []
  private(set) var dates: [Date] = []
  var failOnItemID: String?

  private func record(_ edit: Edit, _ itemID: String, _ date: Date) throws {
    if itemID == failOnItemID { throw Failure() }
    edits.append(edit)
    dates.append(date)
  }

  func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    try record(.read(read, itemID), itemID, date)
  }

  func setStarred(_ starred: Bool, itemID: String, at date: Date) async throws {
    try record(.starred(starred, itemID), itemID, date)
  }

  func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) async throws {
    try record(.saved(saved, itemID), itemID, date)
  }

  func setHidden(_ hidden: Bool, itemID: String, at date: Date) async throws {
    try record(.hidden(hidden, itemID), itemID, date)
  }
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

func row(_ id: String, read: Bool = false, starred: Bool = false, saved: Bool = false) -> ItemRow {
  ItemRow(id: id, isRead: read, isStarred: starred, isSavedForLater: saved)
}
