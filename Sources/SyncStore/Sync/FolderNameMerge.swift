import Foundation
import SwiftData

/// AUR-67: after sync there is exactly one folder per name.
///
/// Folders are keyed by a per-device UUID, so the same folder name created offline on two devices
/// (e.g. the same OPML imported on both before their first sync) arrives as two folders. This pass
/// collapses every group of same-named folders into the one with the smallest id, unioning feed
/// memberships into it and deleting the rest. The survivor is chosen deterministically, so every
/// device picks the same one and the result converges. The engine records each deletion as a
/// forwarding tombstone (``FolderRecord/mergedInto``), so late edits aimed at a merged-away folder
/// land on the survivor (see ``LocalModelApplier``). No feed is lost: deleting a folder only drops
/// memberships, and those were copied to the survivor first.
///
/// Names are grouped by ``FolderNameKey/syncMergeKey(_:)``, which is currently an exact match
/// (AUR-67 B2: whether to match case/whitespace-insensitively like OPML import is pending).
/// Idempotent. Does not save the context.
@MainActor
struct FolderNameMerge {
  let context: ModelContext

  /// Returns merged-away folder id → surviving folder id.
  @discardableResult
  func run() throws -> [String: String] {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    let groups = Dictionary(grouping: folders) { FolderNameKey.syncMergeKey($0.name) }
    var forwards: [String: String] = [:]
    for key in groups.keys.sorted() {
      guard let group = groups[key], group.count > 1 else { continue }
      let sorted = group.sorted { $0.id < $1.id }
      let survivor = sorted[0]
      for duplicate in sorted.dropFirst() {
        Self.moveFeeds(from: duplicate, to: survivor)
        context.delete(duplicate)
        forwards[duplicate.id] = survivor.id
      }
    }
    return forwards
  }

  /// Unions `source`'s feeds into `target` (no duplicates).
  static func moveFeeds(from source: Folder, to target: Folder) {
    for feed in source.feeds
    where !target.feeds.contains(where: { $0.normalizedURL == feed.normalizedURL }) {
      target.feeds.append(feed)
    }
  }
}

/// The one place SyncStore decides when two folder names are "the same folder".
///
/// AUR-67 B2 is pending a product decision: OPML import (`OPMLFolderName.key`) is case- and
/// whitespace-insensitive, while the sync merge currently matches exactly. Both keys live here so
/// switching the merge is a one-line change once decided.
enum FolderNameKey {
  /// Key the sync-time merge groups by. Exact match today.
  static func syncMergeKey(_ name: String) -> String { name }

  /// Case/whitespace-insensitive key, equivalent to `OPMLFolderName.key` (trim, collapse internal
  /// whitespace runs, lowercase). Not used for merging until B2 is decided.
  static func normalizedKey(_ name: String) -> String {
    name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
  }
}
