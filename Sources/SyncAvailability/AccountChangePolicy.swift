import Foundation

/// A change in which iCloud account (if any) this device is using.
public enum CloudAccountTransition: Sendable, Equatable {
  /// An account became available and this device never synced with one before.
  case signedIn(accountID: String?)
  /// The previously known account came back (after sign-out / sign-in, a relaunch, or iCloud
  /// being temporarily unavailable).
  case sameAccountReturned(accountID: String?)
  /// The user signed out of iCloud on this device.
  case signedOut(previousAccountID: String?)
  /// A different Apple ID is now signed in.
  case switchedAccounts(from: String?, to: String?)
}

/// What the sync layer does in response to an account transition.
///
/// There is intentionally **no** "delete local data" action. Local SwiftData is the source of
/// truth on each device, and signing out of iCloud must never silently wipe it (SPEC § Sync;
/// stories 11 and 111). Removing the user's library can only ever be an explicit, separately
/// confirmed user action outside this policy.
public enum CloudAccountChangeAction: Sendable, Hashable {
  /// Keep every local feed, folder, item, state and setting exactly as it is.
  case keepLocalData
  /// Stop sync rounds; local edits keep accumulating as pending in the engine.
  case pauseSync
  /// Run a sync round: push pending edits and pull remote changes.
  case resumeSync
  /// Forget the previous account's change token and mark the whole library for push
  /// (``SyncRoundRunning/prepareForDifferentAccount()``). Never touches user data.
  case rebaselineForNewAccount
}

public enum CloudAccountChangePolicy {
  public static func actions(for transition: CloudAccountTransition) -> Set<CloudAccountChangeAction> {
    switch transition {
    case .signedIn, .sameAccountReturned:
      // Anything edited without iCloud is still pending in the engine; it pushes on resume.
      return [.keepLocalData, .resumeSync]
    case .signedOut:
      return [.keepLocalData, .pauseSync]
    case .switchedAccounts:
      // Keep the library and merge it into the new account rather than dropping it.
      return [.keepLocalData, .rebaselineForNewAccount, .resumeSync]
    }
  }

  /// Classifies a move between two observed account statuses, or returns `nil` when the account
  /// identity did not change in a way that matters (e.g. still unavailable).
  ///
  /// - Parameters:
  ///   - lastKnownAccountID: the last account this device synced with (persisted).
  ///   - hadKnownAccount: whether this device ever had an iCloud account available.
  public static func transition(
    from previous: CloudAccountStatus?,
    to current: CloudAccountStatus,
    lastKnownAccountID: String?,
    hadKnownAccount: Bool
  ) -> CloudAccountTransition? {
    switch current {
    case .available(let newID):
      if previous?.isAvailable == true, previous?.accountID == newID {
        return nil
      }
      guard hadKnownAccount else { return .signedIn(accountID: newID) }
      if let lastKnownAccountID, let newID, lastKnownAccountID != newID {
        return .switchedAccounts(from: lastKnownAccountID, to: newID)
      }
      return .sameAccountReturned(accountID: newID ?? lastKnownAccountID)
    case .noAccount:
      if previous == .noAccount { return nil }
      guard hadKnownAccount else { return nil }  // Never had iCloud: nothing to sign out of.
      return .signedOut(previousAccountID: lastKnownAccountID)
    case .restricted, .temporarilyUnavailable, .couldNotDetermine:
      return nil  // Identity unknown; a pause, not a sign-out.
    }
  }
}
