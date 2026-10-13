import Foundation

/// Inline, dismissible notice explaining that Pulse is running in local-only mode because iCloud
/// can't be used (AUR-45). Shown during onboarding and as a banner over the library; it is purely
/// informational: never a modal, never a gate, and the app keeps working fully on-device.
///
/// Only *persistent* iCloud conditions produce a notice (no account, restricted). Transient
/// conditions (offline, temporarily unavailable, couldn't determine) are left to the Settings
/// "iCloud Sync" row so the user isn't told sync is "off" when it will resume on its own.
public struct LocalOnlyModeNotice: Sendable, Equatable {
  public enum Reason: String, Sendable, Equatable, CaseIterable {
    /// No iCloud account has ever been seen on this device.
    case iCloudOff
    /// The user was signed in before and has since signed out.
    case signedOut
    /// iCloud is blocked by parental controls / device management.
    case restricted
  }

  public var reason: Reason

  /// Always `false`: local-only mode never blocks using the app.
  public var isBlocking: Bool { false }
  /// The user can hide the notice; the Settings row keeps explaining the state.
  public var isDismissible: Bool { true }

  public init(reason: Reason) {
    self.reason = reason
  }

  /// Development-language copy (English). Localization maps `reason.rawValue` keys.
  public var title: String {
    switch reason {
    case .iCloudOff, .restricted: return "Local-only mode"
    case .signedOut: return "Signed out of iCloud"
    }
  }

  public var body: String {
    switch reason {
    case .iCloudOff:
      return "iCloud is off, so sync isn't available. Pulse works fully on this device, and your feeds, folders and reading progress are saved here. Sign in to iCloud in Settings any time to sync across your devices."
    case .signedOut:
      return "Sync is paused. Your library stays on this device and keeps working; it will sync again when you sign back in to iCloud."
    case .restricted:
      return "iCloud is restricted on this device, so sync isn't available. Pulse works fully on this device and saves everything locally."
    }
  }

  /// The notice to show for a given availability state, or `nil` when none should be shown.
  public static func notice(
    for state: SyncAvailabilityState,
    hasEverHadAccount: Bool
  ) -> LocalOnlyModeNotice? {
    switch state {
    case .signedOut:
      return LocalOnlyModeNotice(reason: hasEverHadAccount ? .signedOut : .iCloudOff)
    case .iCloudUnavailable(.restricted):
      return LocalOnlyModeNotice(reason: .restricted)
    case .unknown, .available, .resuming, .offline,
      .iCloudUnavailable(.temporarilyUnavailable), .iCloudUnavailable(.couldNotDetermine):
      return nil
    }
  }
}
