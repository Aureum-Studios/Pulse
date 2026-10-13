import Foundation

/// AUR-67 forwarding of merged-away folders (``FolderRecord/mergedInto``).
enum FolderForwarding {
  /// The folder ids `folderID` forwards to, nearest first, following chains (c → b → a). Stops at
  /// the first id that doesn't forward further or at a cycle.
  static func chain(from folderID: String, forwards: [String: String]) -> [String] {
    var seen: Set<String> = [folderID]
    var result: [String] = []
    var current = folderID
    while let next = forwards[current], seen.insert(next).inserted {
      result.append(next)
      current = next
    }
    return result
  }
}

extension SyncShadowStore {
  /// Merged-away folder id → the folder it was merged into, from every folder shadow.
  func folderForwards() throws -> [String: String] {
    var forwards: [String: String] = [:]
    for case .folder(let folder) in try records(of: .folder) {
      if let survivorID = folder.mergedInto.value { forwards[folder.folderID] = survivorID }
    }
    return forwards
  }

  /// For each merged-away folder in `records` carrying a rename made after the merge, merges that
  /// name into the final survivor's shadow by stamp (no re-stamp) and marks it pending. Returns the
  /// survivor records that changed, to be applied locally.
  func forwardLateRenames(in records: [SyncRecord], forwards: [String: String]) throws -> [SyncRecord] {
    var updated: [SyncRecordKey: SyncRecord] = [:]
    for case .folder(let loser) in records where loser.isDeleted.value && loser.hasRenameAfterMerge {
      guard let survivorID = FolderForwarding.chain(from: loser.folderID, forwards: forwards).last else { continue }
      let key = SyncRecordKey(kind: .folder, id: survivorID)
      guard case .folder(let survivor)? = try record(for: key), !survivor.isDeleted.value else { continue }
      let next = survivor.adoptingName(from: loser)
      guard next != survivor else { continue }
      try save(.folder(next), needsPush: true)
      updated[key] = .folder(next)
    }
    return updated.keys.sorted { $0.id < $1.id }.compactMap { updated[$0] }
  }
}
