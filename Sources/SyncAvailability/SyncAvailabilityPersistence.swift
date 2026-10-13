import Foundation

/// The availability layer's own small durable state, so the next launch can tell "same account
/// returned" from "a different account signed in", and can say "signed out" rather than "never
/// signed in". Pending edits are *not* stored here; the sync engine keeps them in SwiftData.
public struct SyncAvailabilitySnapshot: Sendable, Equatable, Codable {
  public var lastKnownAccountID: String?
  public var hasEverHadAccount: Bool
  public var lastSuccessfulSync: Date?
  /// Reason the user dismissed the local-only notice for (AUR-69). Optional so snapshots written
  /// before AUR-69 still decode.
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
