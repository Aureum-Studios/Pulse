import Foundation
import SwiftData

/// AUR-67: after sync there is exactly one folder per name.
///
/// Folders are keyed by a per-device UUID, so the same folder name created offline on two devices
/// (e.g. the same OPML imported on both before their first sync) arrives as two folders. This pass
/// collapses every group of same-named folders into the one with the smallest id, unioning feed
/// memberships into it and deleting the rest. The survivor is chosen deterministically, so every
/// device picks the same one and the result converges; the next capture turns the change into
/// ordinary records (memberships on the survivor, delete tombstones for the others). No feed is
/// lost: deleting a folder only drops memberships, and those were copied to the survivor first.
/// Names match exactly, as OPML import matches them. Idempotent. Does not save the context.
@MainActor
struct FolderNameMerge {
  let context: ModelContext

  /// Returns the number of folders merged away.
  @discardableResult
  func run() throws -> Int {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    var merged = 0
    for group in Dictionary(grouping: folders, by: \.name).values where group.count > 1 {
      let sorted = group.sorted { $0.id < $1.id }
      let survivor = sorted[0]
      for duplicate in sorted.dropFirst() {
        for feed in duplicate.feeds
        where !survivor.feeds.contains(where: { $0.normalizedURL == feed.normalizedURL }) {
          survivor.feeds.append(feed)
        }
        context.delete(duplicate)
        merged += 1
      }
    }
    return merged
  }
}
