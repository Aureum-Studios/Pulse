import Foundation

/// The seam between the availability layer and the sync engine. `SyncStore.SyncEngine` (AUR-22)
/// conforms to this; Linux tests use a fake.
///
/// The engine already keeps captured local edits pending (its `SyncShadow.needsPush` outbox) until
/// a push succeeds, so offline / signed-out edits are never lost. This layer only decides *when* a
/// round may run, reacts to account changes, and reports status.
@MainActor
public protocol SyncRoundRunning: AnyObject {
  /// Stamps local edits made since the last capture and queues them for push. Local-only and
  /// cheap; must work with no network and no iCloud account. Returns the number of changed records.
  @discardableResult
  func captureLocalChanges() throws -> Int

  /// One full fetch → merge → push round. Throwing leaves every captured edit pending.
  func runSyncRound() async throws

  /// Local changes the cloud does not have yet (for the Settings status).
  func pendingChangeCount() throws -> Int

  /// A different Apple ID is now signed in: forget the previous account's change token and mark
  /// every synced record as needing push, so the local library merges into the new account.
  /// Must not delete or modify any user data.
  func prepareForDifferentAccount() throws
}

/// Coarse classification of a failed sync round.
public enum SyncFailureKind: Error, Sendable, Equatable {
  /// The network or CloudKit service is unreachable.
  case networkUnavailable
  /// The iCloud account can't be used (not signed in, temporarily unavailable).
  case accountUnavailable
  /// Anything else. Retried on the next trigger; pending edits are kept.
  case other(String)

  /// Maps engine/transport errors (CloudKit errors on Apple platforms, `URLError`, or a
  /// `SyncFailureKind` thrown directly by a fake) to a failure kind.
  public init(classifying error: any Error) {
    if let kind = error as? SyncFailureKind {
      self = kind
      return
    }
    #if canImport(CloudKit)
    if let kind = SyncFailureKind(cloudKitError: error) {
      self = kind
      return
    }
    #endif
    if let urlError = error as? URLError {
      switch urlError.code {
      case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
        .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
        self = .networkUnavailable
        return
      default:
        break
      }
    }
    self = .other(String(describing: error))
  }
}
