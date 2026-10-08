#if canImport(CloudKit)
import CloudKit
import CryptoKit
import Foundation

public enum CloudKitSyncTransportError: Error, Sendable {
  /// A CloudKit record had no decodable payload.
  case missingPayload(recordName: String)
  /// A stored change token could not be unarchived.
  case invalidChangeToken
  /// Other devices kept changing the same records faster than this push could merge them.
  case conflictRetriesExhausted
}

/// ``SyncTransport`` over the user's CloudKit **private** database: Apple ID only, no custom
/// backend or accounts.
///
/// Each ``SyncRecord`` is one `CKRecord` of type `PulseSyncRecord` in a custom zone (custom zones
/// are what provide change tokens). The record name is derived from a hash of the sync key, so the
/// same feed URL maps to the same CloudKit record on every device. The encoded record lives in an
/// encrypted `payload` field; `kind` is a plain field for inspection in the CloudKit console.
///
/// `push` honours the transport merge contract with optimistic locking: fetch the server copies,
/// merge, save with `.ifServerRecordUnchanged`, and re-merge any record another device changed in
/// between.
///
/// Requires the app's iCloud/CloudKit entitlement and container; not exercised by unit tests.
public struct CloudKitSyncTransport: SyncTransport {
  public static let defaultZoneName = "PulseSync"

  static let recordType = "PulseSyncRecord"
  static let payloadField = "payload"
  static let kindField = "kind"
  /// CloudKit rejects modify operations above 400 records.
  static let batchSize = 200
  static let maximumConflictRetries = 5

  private let database: CKDatabase
  private let zoneID: CKRecordZone.ID

  public init(container: CKContainer, zoneName: String = CloudKitSyncTransport.defaultZoneName) {
    self.database = container.privateCloudDatabase
    self.zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
  }

  // MARK: - SyncTransport

  public func push(_ records: [SyncRecord]) async throws {
    for start in stride(from: 0, to: records.count, by: Self.batchSize) {
      let batch = Array(records[start..<min(start + Self.batchSize, records.count)])
      try await withZone { try await pushBatch(batch) }
    }
  }

  public func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet {
    let serverToken = try token.map(Self.decodeToken)
    return try await withZone {
      do {
        return try await fetchAllChanges(since: serverToken)
      } catch let error as CKError where error.code == .changeTokenExpired {
        return try await fetchAllChanges(since: nil)
      }
    }
  }

  // MARK: - Push

  private func pushBatch(_ batch: [SyncRecord]) async throws {
    var pending = try Dictionary(
      batch.map { (recordID(for: $0.key), $0) },
      uniquingKeysWith: { try $0.merged(with: $1) }
    )
    for _ in 0..<Self.maximumConflictRetries {
      let serverRecords = try await database.records(for: Array(pending.keys))
      var toSave: [CKRecord] = []
      for (recordID, record) in pending {
        let ckRecord: CKRecord
        let merged: SyncRecord
        switch serverRecords[recordID] {
        case .success(let existing):
          ckRecord = existing
          merged = try Self.decode(existing).merged(with: record)
        case .failure(let error as CKError) where error.code == .unknownItem:
          ckRecord = CKRecord(recordType: Self.recordType, recordID: recordID)
          merged = record
        case .failure(let error):
          throw error
        case nil:
          ckRecord = CKRecord(recordType: Self.recordType, recordID: recordID)
          merged = record
        }
        ckRecord[Self.kindField] = merged.key.kind.rawValue
        ckRecord.encryptedValues[Self.payloadField] = try SyncRecordCoding.encode(merged)
        toSave.append(ckRecord)
      }

      let (saveResults, _) = try await database.modifyRecords(
        saving: toSave,
        deleting: [],
        savePolicy: .ifServerRecordUnchanged,
        atomically: false
      )
      var conflicted: [CKRecord.ID: SyncRecord] = [:]
      for (recordID, result) in saveResults {
        guard case .failure(let error) = result else { continue }
        guard let ckError = error as? CKError, ckError.code == .serverRecordChanged,
          let record = pending[recordID]
        else { throw error }
        conflicted[recordID] = record
      }
      guard !conflicted.isEmpty else { return }
      pending = conflicted
    }
    throw CloudKitSyncTransportError.conflictRetriesExhausted
  }

  // MARK: - Fetch

  private func fetchAllChanges(since start: CKServerChangeToken?) async throws -> SyncChangeSet {
    var token = start
    var records: [SyncRecord] = []
    while true {
      let page = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
      for (_, result) in page.modificationResultsByID {
        records.append(try Self.decode(try result.get().record))
      }
      token = page.changeToken
      if !page.moreComing {
        return SyncChangeSet(records: records, token: try Self.encodeToken(page.changeToken))
      }
    }
  }

  // MARK: - Zone

  /// Runs `operation`, creating the zone and retrying once if it doesn't exist yet.
  private func withZone<T>(_ operation: () async throws -> T) async throws -> T {
    do {
      return try await operation()
    } catch let error as CKError where error.code == .zoneNotFound {
      try await createZone()
      return try await operation()
    }
  }

  private func createZone() async throws {
    let (saveResults, _) = try await database.modifyRecordZones(
      saving: [CKRecordZone(zoneID: zoneID)],
      deleting: []
    )
    if case .failure(let error) = saveResults[zoneID] {
      throw error
    }
  }

  // MARK: - Mapping

  private func recordID(for key: SyncRecordKey) -> CKRecord.ID {
    // Keys can be long arbitrary URLs; CloudKit record names must be short ASCII.
    let digest = SHA256.hash(data: Data(key.id.utf8)).map { String(format: "%02x", $0) }.joined()
    return CKRecord.ID(recordName: "\(key.kind.rawValue)-\(digest)", zoneID: zoneID)
  }

  private static func decode(_ record: CKRecord) throws -> SyncRecord {
    guard let data: Data = record.encryptedValues[payloadField] else {
      throw CloudKitSyncTransportError.missingPayload(recordName: record.recordID.recordName)
    }
    return try SyncRecordCoding.decode(data)
  }

  private static func encodeToken(_ token: CKServerChangeToken) throws -> SyncChangeToken {
    SyncChangeToken(data: try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true))
  }

  private static func decodeToken(_ token: SyncChangeToken) throws -> CKServerChangeToken {
    guard
      let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: token.data)
    else { throw CloudKitSyncTransportError.invalidChangeToken }
    return decoded
  }
}
#endif
