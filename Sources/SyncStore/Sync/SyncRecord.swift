import Foundation

/// The kinds of data that sync. Item content is deliberately absent: every device fetches its own.
public enum SyncRecordKind: String, Codable, Sendable, CaseIterable {
  case settings
  case feed
  case folder
  case membership
  case itemState

  /// Apply order, parents before children: feeds and folders exist before memberships and
  /// item references point at them.
  var applyRank: Int {
    switch self {
    case .settings: 0
    case .feed: 1
    case .folder: 2
    case .membership: 3
    case .itemState: 4
    }
  }
}

/// Identity of a synced record: same key on two devices means "the same thing".
public struct SyncRecordKey: Codable, Sendable, Hashable {
  public let kind: SyncRecordKind
  public let id: String

  public init(kind: SyncRecordKind, id: String) {
    self.kind = kind
    self.id = id
  }

  /// Flat string form, unique across kinds; used as the local shadow's primary key.
  var storageKey: String { "\(kind.rawValue):\(id)" }
}

public enum SyncRecordError: Error, Equatable, Sendable {
  /// Two different records were asked to merge — always a programming error upstream.
  case mismatchedKeys(SyncRecordKey, SyncRecordKey)
}

/// One unit of synced state, as stored locally (shadow) and in the cloud.
///
/// Every field is an ``LWWRegister``; merging two versions of the same record merges each
/// field independently (per-field last-writer-wins). Deletions are fields too (tombstones), so
/// a delete is just a newer write that a stale device's older edits can't beat.
public enum SyncRecord: Codable, Sendable, Equatable {
  case settings(SettingsRecord)
  case feed(FeedRecord)
  case folder(FolderRecord)
  case membership(MembershipRecord)
  case itemState(ItemStateRecord)

  public var key: SyncRecordKey {
    switch self {
    case .settings(let record): SyncRecordKey(kind: .settings, id: record.id)
    case .feed(let record): SyncRecordKey(kind: .feed, id: record.feedURL)
    case .folder(let record): SyncRecordKey(kind: .folder, id: record.folderID)
    case .membership(let record): SyncRecordKey(kind: .membership, id: record.id)
    case .itemState(let record): SyncRecordKey(kind: .itemState, id: record.itemID)
    }
  }

  /// Per-field LWW merge of two versions of the same record. Commutative, associative and
  /// idempotent, so any device (or the server) can merge in any order and reach the same result.
  public func merged(with other: SyncRecord) throws -> SyncRecord {
    guard key == other.key else { throw SyncRecordError.mismatchedKeys(key, other.key) }
    switch (self, other) {
    case let (.settings(lhs), .settings(rhs)): return .settings(lhs.merged(with: rhs))
    case let (.feed(lhs), .feed(rhs)): return .feed(lhs.merged(with: rhs))
    case let (.folder(lhs), .folder(rhs)): return .folder(lhs.merged(with: rhs))
    case let (.membership(lhs), .membership(rhs)): return .membership(lhs.merged(with: rhs))
    case let (.itemState(lhs), .itemState(rhs)): return .itemState(lhs.merged(with: rhs))
    default: throw SyncRecordError.mismatchedKeys(key, other.key)
    }
  }
}

/// The single wire/storage encoding of ``SyncRecord`` (JSON, sorted keys for stable bytes).
/// Shared by the local shadow store and transports so every copy round-trips identically.
public enum SyncRecordCoding {
  public static func encode(_ record: SyncRecord) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(record)
  }

  public static func decode(_ data: Data) throws -> SyncRecord {
    try JSONDecoder().decode(SyncRecord.self, from: data)
  }
}
