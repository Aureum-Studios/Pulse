import Foundation

/// What the Settings "iCloud Sync" row shows. Always informational: it never blocks the UI,
/// never presents a modal, and never asks the user to act before they can keep reading.
public struct SyncStatusSummary: Sendable, Equatable {
  public enum Severity: Sendable, Equatable {
    case normal
    case info
    case warning
  }

  /// Stable identifier for the message; the UI maps it to a localized string.
  /// Raw values are persisted (`SyncAvailabilitySnapshot.dismissedLocalOnlyMessage`); renaming a
  /// case needs a migration.
  public enum Message: String, Sendable, Equatable, CaseIterable, Codable {
    case checking
    case upToDate
    case syncing
    case offline
    case signedOut
    case neverSignedIn
    case restricted
    case temporarilyUnavailable
    case couldNotDetermine
    /// Not produced since AUR-72 (a library store that can't be opened shows the data-load error
    /// screen and no session starts). Kept because `Message` raw values are persisted (the
    /// dismissed notice in `SyncAvailabilitySnapshot`), so older snapshots naming it still decode.
    case localStoreUnavailable
    case deviceIdentityUnavailable

    public init(disabledReason: SyncDisabledReason) {
      switch disabledReason {
      case .deviceIdentityUnavailable: self = .deviceIdentityUnavailable
      }
    }

    /// Development-language copy (English). Localization maps `rawValue` keys.
    public var defaultText: String {
      switch self {
      case .checking:
        return "Checking iCloud…"
      case .upToDate:
        return "Synced with iCloud."
      case .syncing:
        return "Syncing with iCloud…"
      case .offline:
        return "You're offline. Pulse keeps working, and your changes will sync when you reconnect."
      case .signedOut:
        return "You're signed out of iCloud. Your library stays on this device and will sync when you sign back in."
      case .neverSignedIn:
        return "iCloud sync is off. Pulse works fully on this device. Sign in to iCloud to sync your library across devices."
      case .restricted:
        return "iCloud is restricted on this device. Pulse keeps working locally."
      case .temporarilyUnavailable:
        return "iCloud is temporarily unavailable. Pulse keeps working, and sync will resume automatically."
      case .couldNotDetermine:
        return "Couldn't reach iCloud. Pulse keeps working, and sync will resume automatically."
      case .localStoreUnavailable:
        return "Pulse couldn't open your library on this device. Sync is off until Pulse can open your library."
      case .deviceIdentityUnavailable:
        return "Sync is off because Pulse couldn't save this device's sync ID. Your library stays on this device, and Pulse will try again automatically."
      }
    }
  }

  public var state: SyncAvailabilityState
  public var message: Message
  public var severity: Severity
  /// Local changes not yet confirmed by iCloud.
  public var pendingChangeCount: Int
  public var lastSuccessfulSync: Date?

  /// Always `false`: sync problems never block using the app.
  public var isBlocking: Bool { false }

  public init(
    state: SyncAvailabilityState,
    pendingChangeCount: Int,
    lastSuccessfulSync: Date?,
    hasEverHadAccount: Bool
  ) {
    self.state = state
    self.pendingChangeCount = pendingChangeCount
    self.lastSuccessfulSync = lastSuccessfulSync
    switch state {
    case .unknown:
      message = .checking
      severity = .normal
    case .available:
      message = .upToDate
      severity = .normal
    case .resuming:
      message = .syncing
      severity = .normal
    case .offline:
      message = .offline
      severity = .info
    case .signedOut:
      message = hasEverHadAccount ? .signedOut : .neverSignedIn
      severity = hasEverHadAccount ? .warning : .info
    case .iCloudUnavailable(.restricted):
      message = .restricted
      severity = .info
    case .iCloudUnavailable(.temporarilyUnavailable):
      message = .temporarilyUnavailable
      severity = .warning
    case .iCloudUnavailable(.couldNotDetermine):
      message = .couldNotDetermine
      severity = .warning
    case .disabled(let reason):
      message = Message(disabledReason: reason)
      severity = .warning
    }
  }
}
