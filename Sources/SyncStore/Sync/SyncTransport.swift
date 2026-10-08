import Foundation

/// Opaque resume point issued by a ``SyncTransport``. Persist it and pass it back to receive only
/// changes made after it.
public struct SyncChangeToken: Codable, Sendable, Hashable {
  public let data: Data

  public init(data: Data) {
    self.data = data
  }
}

/// Records changed since a token, plus the token to resume from next time.
public struct SyncChangeSet: Sendable {
  public let records: [SyncRecord]
  public let token: SyncChangeToken

  public init(records: [SyncRecord], token: SyncChangeToken) {
    self.records = records
    self.token = token
  }
}

/// The cloud boundary: a shared store of ``SyncRecord``s that every device of one user reads and
/// writes (in production the user's CloudKit private database, see `CloudKitSyncTransport`).
///
/// This is the only seam the sync engine talks to; tests substitute an in-memory fake shared by
/// several simulated devices.
public protocol SyncTransport: Sendable {
  /// Uploads records.
  ///
  /// Contract: afterwards the stored record for each key is `stored.merged(with: pushed)` (or
  /// `pushed` when nothing was stored). A transport must never blindly overwrite, otherwise two
  /// devices pushing concurrently would lose each other's newer fields.
  func push(_ records: [SyncRecord]) async throws

  /// Every record changed after `token` (all records when `token` is nil) and a new token.
  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet
}
