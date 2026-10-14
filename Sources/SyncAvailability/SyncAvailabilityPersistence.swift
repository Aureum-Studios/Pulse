import Foundation

/// The availability layer's own small durable state, so the next launch can tell "same account
/// returned" from "a different account signed in", and can say "signed out" rather than "never
/// signed in". Pending edits are *not* stored here; the sync engine keeps them in SwiftData.
public struct SyncAvailabilitySnapshot: Sendable, Equatable, Codable {
  public var lastKnownAccountID: String?
  public var hasEverHadAccount: Bool
  public var lastSuccessfulSync: Date?
  /// Reason the user dismissed the local-only notice for (AUR-69). Stored as the
  /// ``SyncStatusSummary/Message`` raw value, so those raw values are a persisted contract.
  /// Decoding is tolerant: a missing, unknown, or malformed value becomes `nil` and never
  /// invalidates the rest of the snapshot (losing the account ID would skip a rebaseline).
  public var dismissedLocalOnlyMessage: SyncStatusSummary.Message?

  public init(
    lastKnownAccountID: String? = nil,
    hasEverHadAccount: Bool = false,
    lastSuccessfulSync: Date? = nil,
    dismissedLocalOnlyMessage: SyncStatusSummary.Message? = nil
  ) {
    self.lastKnownAccountID = lastKnownAccountID
    self.hasEverHadAccount = hasEverHadAccount
    self.lastSuccessfulSync = lastSuccessfulSync
    self.dismissedLocalOnlyMessage = dismissedLocalOnlyMessage
  }

  private enum CodingKeys: String, CodingKey {
    case lastKnownAccountID, hasEverHadAccount, lastSuccessfulSync, dismissedLocalOnlyMessage
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    lastKnownAccountID = try container.decodeIfPresent(String.self, forKey: .lastKnownAccountID)
    hasEverHadAccount = try container.decode(Bool.self, forKey: .hasEverHadAccount)
    lastSuccessfulSync = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulSync)
    let rawDismissed = try? container.decodeIfPresent(String.self, forKey: .dismissedLocalOnlyMessage)
    dismissedLocalOnlyMessage = rawDismissed.flatMap { $0 }.flatMap(SyncStatusSummary.Message.init(rawValue:))
  }
}

public protocol SyncAvailabilityPersisting: Sendable {
  func load() -> SyncAvailabilitySnapshot?
  func save(_ snapshot: SyncAvailabilitySnapshot)
}

/// Process-lifetime storage (tests, previews).
public final class InMemorySyncAvailabilityPersistence: SyncAvailabilityPersisting, @unchecked Sendable {
  private let lock = NSLock()
  private var stored: SyncAvailabilitySnapshot?

  public init(_ initial: SyncAvailabilitySnapshot? = nil) {
    stored = initial
  }

  public func load() -> SyncAvailabilitySnapshot? {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  public func save(_ snapshot: SyncAvailabilitySnapshot) {
    lock.lock()
    defer { lock.unlock() }
    stored = snapshot
  }
}

/// JSON file storage (e.g. Application Support). Losing this file only costs a redundant full
/// push later; it never affects library data.
public struct JSONFileSyncAvailabilityPersistence: SyncAvailabilityPersisting {
  public let fileURL: URL

  public init(fileURL: URL) {
    self.fileURL = fileURL
  }

  public func load() -> SyncAvailabilitySnapshot? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    return try? JSONDecoder().decode(SyncAvailabilitySnapshot.self, from: data)
  }

  public func save(_ snapshot: SyncAvailabilitySnapshot) {
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
    } catch {
      // Best effort; see type docs.
    }
  }
}
