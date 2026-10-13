import Foundation
@testable import SyncStore

/// In-memory stand-in for the CloudKit private database, shared by several simulated devices.
///
/// Honours the `SyncTransport` merge contract, round-trips every record through the wire encoding,
/// and keeps every pushed payload so tests can assert what (never) leaves a device.
actor FakeSyncTransport: SyncTransport {
  enum Failure: Error {
    case unreachable
    case malformedToken
  }

  private struct Stored {
    var data: Data
    var version: Int
  }

  private var stored: [SyncRecordKey: Stored] = [:]
  private var version = 0
  private var isReachable = true
  /// Raw bytes of every pushed record, in push order.
  private(set) var pushedPayloads: [Data] = []

  func setReachable(_ reachable: Bool) {
    isReachable = reachable
  }

  func push(_ records: [SyncRecord]) throws {
    guard isReachable else { throw Failure.unreachable }
    for record in records {
      let payload = try SyncRecordCoding.encode(record)
      pushedPayloads.append(payload)
      let incoming = try SyncRecordCoding.decode(payload)
      let merged: SyncRecord
      if let existing = stored[record.key] {
        let current = try SyncRecordCoding.decode(existing.data)
        merged = try current.merged(with: incoming)
        guard merged != current else { continue }
      } else {
        merged = incoming
      }
      version += 1
      stored[record.key] = Stored(data: try SyncRecordCoding.encode(merged), version: version)
    }
  }

  /// Stores raw bytes under `key`, bypassing encoding (simulates a record written by another build).
  func injectRaw(_ data: Data, for key: SyncRecordKey) {
    version += 1
    stored[key] = Stored(data: data, version: version)
  }

  func fetchChanges(since token: SyncChangeToken?) throws -> SyncChangeSet {
    guard isReachable else { throw Failure.unreachable }
    var after = 0
    if let token {
      guard let decoded = Int(String(decoding: token.data, as: UTF8.self)) else { throw Failure.malformedToken }
      after = decoded
    }
    let changed = stored.values.filter { $0.version > after }.sorted { $0.version < $1.version }
    return SyncChangeSet(
      records: try changed.map { try SyncRecordCoding.decode($0.data) },
      token: SyncChangeToken(data: Data(String(version).utf8))
    )
  }

  func records(of kind: SyncRecordKind) throws -> [SyncRecord] {
    try stored.filter { $0.key.kind == kind }.values.map { try SyncRecordCoding.decode($0.data) }
  }

  /// Every pushed payload as text, for "never leaves the device" assertions.
  func pushedText() -> String {
    pushedPayloads.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
  }
}
