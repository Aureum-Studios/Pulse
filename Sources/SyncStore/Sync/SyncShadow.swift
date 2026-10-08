import Foundation
import SwiftData

/// Last merged state of one synced record on this device (the per-field timestamps the user-facing
/// models don't carry), plus whether the cloud may still lack part of it.
///
/// Kept separate from Feed/Folder/ItemState/Settings so sync metadata is purely additive.
@Model
final class SyncShadow {
  @Attribute(.unique) var storageKey: String
  var kindRaw: String
  /// ``SyncRecordCoding``-encoded ``SyncRecord``.
  var recordData: Data
  var needsPush: Bool

  init(storageKey: String, kindRaw: String, recordData: Data, needsPush: Bool) {
    self.storageKey = storageKey
    self.kindRaw = kindRaw
    self.recordData = recordData
    self.needsPush = needsPush
  }
}

/// Where this device's next fetch resumes. Saved in the same context save as the records it
/// covers, so a crash can never advance the token past changes that weren't applied.
@Model
final class SyncCursor {
  static let singletonID = "default"

  @Attribute(.unique) var id: String
  var tokenData: Data?

  init(id: String = SyncCursor.singletonID, tokenData: Data? = nil) {
    self.id = id
    self.tokenData = tokenData
  }
}

/// Typed view of all shadows, grouped by kind for change capture.
struct SyncShadowSet: Sendable {
  var settings: SettingsRecord?
  var feeds: [String: FeedRecord] = [:]
  var folders: [String: FolderRecord] = [:]
  var memberships: [String: MembershipRecord] = [:]
  var itemStates: [String: ItemStateRecord] = [:]

  init(_ records: [SyncRecord]) {
    for record in records {
      switch record {
      case .settings(let value): settings = value
      case .feed(let value): feeds[value.feedURL] = value
      case .folder(let value): folders[value.folderID] = value
      case .membership(let value): memberships[value.id] = value
      case .itemState(let value): itemStates[value.itemID] = value
      }
    }
  }
}

enum SyncShadowError: Error, Equatable {
  /// A shadow row's stored kind disagrees with its decoded record: corrupt local metadata.
  case kindMismatch(SyncRecordKey)
}

/// Reads and writes ``SyncShadow`` / ``SyncCursor`` rows. Does not save the context; the engine
/// owns transaction boundaries.
@MainActor
struct SyncShadowStore {
  let context: ModelContext

  func allRecords() throws -> [SyncRecord] {
    try context.fetch(FetchDescriptor<SyncShadow>()).map { try SyncRecordCoding.decode($0.recordData) }
  }

  func records(of kind: SyncRecordKind) throws -> [SyncRecord] {
    let kindRaw = kind.rawValue
    let descriptor = FetchDescriptor<SyncShadow>(predicate: #Predicate { $0.kindRaw == kindRaw })
    return try context.fetch(descriptor).map { try SyncRecordCoding.decode($0.recordData) }
  }

  func membershipRecords() throws -> [MembershipRecord] {
    try records(of: .membership).map { record in
      guard case .membership(let membership) = record else { throw SyncShadowError.kindMismatch(record.key) }
      return membership
    }
  }

  func itemStateRecords() throws -> [ItemStateRecord] {
    try records(of: .itemState).map { record in
      guard case .itemState(let state) = record else { throw SyncShadowError.kindMismatch(record.key) }
      return state
    }
  }

  func record(for key: SyncRecordKey) throws -> SyncRecord? {
    try entry(for: key).map { try SyncRecordCoding.decode($0.recordData) }
  }

  func save(_ record: SyncRecord, needsPush: Bool) throws {
    let data = try SyncRecordCoding.encode(record)
    if let existing = try entry(for: record.key) {
      existing.recordData = data
      existing.needsPush = needsPush
    } else {
      context.insert(
        SyncShadow(
          storageKey: record.key.storageKey,
          kindRaw: record.key.kind.rawValue,
          recordData: data,
          needsPush: needsPush
        )
      )
    }
  }

  func pendingRecords() throws -> [SyncRecord] {
    let descriptor = FetchDescriptor<SyncShadow>(predicate: #Predicate { $0.needsPush })
    return try context.fetch(descriptor).map { try SyncRecordCoding.decode($0.recordData) }
  }

  /// Clears `needsPush` only where the shadow still equals what was pushed; a record re-captured
  /// while the push was in flight stays pending.
  func markPushed(_ pushed: [SyncRecord]) throws {
    for record in pushed {
      guard let entry = try entry(for: record.key) else { continue }
      if try SyncRecordCoding.decode(entry.recordData) == record {
        entry.needsPush = false
      }
    }
  }

  func changeToken() throws -> SyncChangeToken? {
    try cursor()?.tokenData.map(SyncChangeToken.init(data:))
  }

  func setChangeToken(_ token: SyncChangeToken) throws {
    if let cursor = try cursor() {
      cursor.tokenData = token.data
    } else {
      context.insert(SyncCursor(tokenData: token.data))
    }
  }

  private func entry(for key: SyncRecordKey) throws -> SyncShadow? {
    let storageKey = key.storageKey
    var descriptor = FetchDescriptor<SyncShadow>(predicate: #Predicate { $0.storageKey == storageKey })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  private func cursor() throws -> SyncCursor? {
    let singletonID = SyncCursor.singletonID
    var descriptor = FetchDescriptor<SyncCursor>(predicate: #Predicate { $0.id == singletonID })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }
}
