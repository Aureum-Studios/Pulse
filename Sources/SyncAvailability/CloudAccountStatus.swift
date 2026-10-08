import Foundation

/// Platform-neutral view of the user's iCloud account, as reported by CloudKit
/// (`CKAccountStatus` + user record ID) or by a fake in tests.
public enum CloudAccountStatus: Sendable, Equatable {
  /// iCloud is signed in and usable. `accountID` is an opaque, stable identifier for the
  /// Apple ID (CloudKit user record name) used to tell "same account came back" apart from
  /// "a different account signed in". `nil` when it could not be determined.
  case available(accountID: String?)
  /// No iCloud account is signed in on this device (never signed in, or signed out).
  case noAccount
  /// iCloud is blocked by parental controls / device management.
  case restricted
  /// Signed in but temporarily unusable (e.g. terms not accepted, account being set up).
  case temporarilyUnavailable
  /// CloudKit could not report a status (e.g. the status check itself failed).
  case couldNotDetermine

  public var isAvailable: Bool {
    if case .available = self { return true }
    return false
  }

  public var accountID: String? {
    if case .available(let id) = self { return id }
    return nil
  }
}

/// Source of the current iCloud account status. The production implementation wraps
/// `CKContainer.accountStatus()` (see `CloudKitAccountStatusProvider`); tests use a fake.
public protocol CloudAccountStatusProviding: Sendable {
  func accountStatus() async -> CloudAccountStatus
}
