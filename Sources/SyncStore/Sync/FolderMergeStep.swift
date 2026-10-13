import Foundation
import SwiftData

/// AUR-67 post-apply step of a sync round: after sync there is exactly one folder per name.
///
/// Folders are keyed by a per-device UUID, so the same folder name can exist twice: created offline
/// on two devices (e.g. the same OPML imported on both before their first sync), or a folder renamed
/// into a name that is already taken, on any device including a single one. Both merge. Names
/// match by ``FolderNameKey`` (case- and spacing-insensitive, the same rule as OPML import).
///
/// Each group of same-named folders collapses into the one with the smallest id, which keeps its own
/// name; feed memberships are unioned into it and the rest are deleted. The survivor is chosen
/// deterministically, so every device picks the same one and the result converges. The merge is
/// captured as ordinary edits (survivor memberships, delete tombstones), then each loser is marked
/// ``FolderRecord/mergedInto`` its survivor: a forwarding tombstone, so late edits aimed at it
/// land on the survivor (see ``LocalModelApplier``). No feed is lost: deleting a folder only drops
/// memberships, and those were copied to the survivor first. Idempotent.
///
/// Also captures local changes made by redirected late edits, so they push in the same round.
/// Saves the context; it runs after the round's apply save and before the push.
@MainActor
struct FolderMergeStep {
  let context: ModelContext
  let shadows: SyncShadowStore
  let stamper: SyncStamper
  /// The engine's local-change capture.
  let captureLocalChanges: () throws -> Int

  /// Returns merged-away folder id → surviving folder id.
  @discardableResult
  func run() throws -> [String: String] {
    let forwards = try mergeLocalFolders()
    _ = try captureLocalChanges()
    guard !forwards.isEmpty else { return forwards }
    for (loserID, survivorID) in forwards.sorted(by: { $0.key < $1.key }) {
      guard case .folder(let record)? = try shadows.record(for: SyncRecordKey(kind: .folder, id: loserID)) else {
        continue
      }
      let forwarded = record.writingMergedInto(survivorID, using: stamper)
      if forwarded != record { try shadows.save(.folder(forwarded), needsPush: true) }
    }
    try context.save()
    return forwards
  }

  private func mergeLocalFolders() throws -> [String: String] {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    let groups = Dictionary(grouping: folders) { FolderNameKey.key($0.name) }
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
