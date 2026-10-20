import Foundation

/// Why sync is not running even though the user may be signed in.
public enum SyncUnavailableReason: Sendable, Equatable {
  case restricted
  case temporarilyUnavailable
  case couldNotDetermine
}

/// Why the host turned sync off (AUR-69). Sync must not run, and edits must not be stamped, until
/// the problem is gone. The controller retries on `retryDisabledSync()` (Try Again),
/// `refreshAccountStatus()` and `syncNow()`; the host calls these on foreground and account
/// changes. It turns sync back on once a retry succeeds (AUR-76).
/// (A library store that can't be opened is not a reason: since AUR-72 the app shows its data-load
/// error screen instead of starting a session.)
public enum SyncDisabledReason: Sendable, Equatable {
  /// No persisted device ID: syncing with a throwaway ID would add a new per-device entry to
  /// synced registers on every launch.
  case deviceIdentityUnavailable
}

/// Coarse sync availability. Every case is non-blocking: local reads and writes against the
/// on-device store work identically in all of them. Only cloud sync is affected.
public enum SyncAvailabilityState: Sendable, Equatable {
  /// Status has not been checked yet (app launch).
  case unknown
  /// iCloud reachable and nothing in flight.
  case available
  /// iCloud is usable again; pending local changes are being pushed and remote changes pulled.
  case resuming
  /// iCloud account is fine but the network is not reachable. Changes queue locally.
  case offline
  /// No iCloud account on the device (never signed in or signed out).
  case signedOut
  /// iCloud signed in but cannot be used right now.
  case iCloudUnavailable(SyncUnavailableReason)
  /// The host disabled sync for this session (see ``SyncDisabledReason``).
  case disabled(SyncDisabledReason)

  /// True when a push/pull should be attempted.
  public var canSync: Bool {
    switch self {
    case .available, .resuming: return true
    case .unknown, .offline, .signedOut, .iCloudUnavailable, .disabled: return false
    }
  }

  /// Pure mapping from inputs to state (ignores the transient `.resuming` phase, which the
  /// controller layers on top while it drains the pending queue).
  public static func evaluate(
    account: CloudAccountStatus,
    isNetworkReachable: Bool
  ) -> SyncAvailabilityState {
    switch account {
    case .noAccount:
      return .signedOut
    case .restricted:
      return .iCloudUnavailable(.restricted)
    case .temporarilyUnavailable:
      return .iCloudUnavailable(.temporarilyUnavailable)
    case .couldNotDetermine:
      // Most often caused by having no network at launch; prefer the more actionable state.
      return isNetworkReachable ? .iCloudUnavailable(.couldNotDetermine) : .offline
    case .available:
      return isNetworkReachable ? .available : .offline
    }
  }
}
