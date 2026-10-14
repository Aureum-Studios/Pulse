import Foundation
import Testing
@testable import SyncAvailability

struct CloudAccountChangePolicyTests {
  static let allTransitions: [CloudAccountTransition] = [
    .signedIn(accountID: "A"),
    .signedIn(accountID: nil),
    .sameAccountReturned(accountID: "A"),
    .signedOut(previousAccountID: "A"),
    .signedOut(previousAccountID: nil),
    .switchedAccounts(from: "A", to: "B"),
  ]

  @Test(arguments: allTransitions)
  func everyTransitionKeepsLocalData(_ transition: CloudAccountTransition) {
    #expect(CloudAccountChangePolicy.actions(for: transition).contains(.keepLocalData))
  }

  @Test
  func signOutOnlyPauses_andOnlyAnAccountSwitchRebaselines() {
    typealias P = CloudAccountChangePolicy
    #expect(P.actions(for: .signedOut(previousAccountID: "A")) == [.keepLocalData, .pauseSync])
    #expect(P.actions(for: .sameAccountReturned(accountID: "A")) == [.keepLocalData, .resumeSync])
    #expect(P.actions(for: .signedIn(accountID: "A")) == [.keepLocalData, .resumeSync])
    #expect(
      P.actions(for: .switchedAccounts(from: "A", to: "B"))
        == [.keepLocalData, .rebaselineForNewAccount, .resumeSync]
    )
  }

  @Test
  func classifiesTransitions() {
    typealias P = CloudAccountChangePolicy
    // First account ever.
    #expect(P.transition(from: nil, to: .available(accountID: "A"), lastKnownAccountID: nil, hadKnownAccount: false)
      == .signedIn(accountID: "A"))
    // Relaunch with the same account.
    #expect(P.transition(from: nil, to: .available(accountID: "A"), lastKnownAccountID: "A", hadKnownAccount: true)
      == .sameAccountReturned(accountID: "A"))
    // Unchanged.
    #expect(P.transition(from: .available(accountID: "A"), to: .available(accountID: "A"), lastKnownAccountID: "A", hadKnownAccount: true)
      == nil)
    // Sign-out.
    #expect(P.transition(from: .available(accountID: "A"), to: .noAccount, lastKnownAccountID: "A", hadKnownAccount: true)
      == .signedOut(previousAccountID: "A"))
    // Never had iCloud → no sign-out transition.
    #expect(P.transition(from: nil, to: .noAccount, lastKnownAccountID: nil, hadKnownAccount: false) == nil)
    // Switch.
    #expect(P.transition(from: .noAccount, to: .available(accountID: "B"), lastKnownAccountID: "A", hadKnownAccount: true)
      == .switchedAccounts(from: "A", to: "B"))
    // Unknown identity after having one: assume same account rather than wiping/merging.
    #expect(P.transition(from: .noAccount, to: .available(accountID: nil), lastKnownAccountID: "A", hadKnownAccount: true)
      == .sameAccountReturned(accountID: "A"))
    // Temporarily unavailable is a pause, not a sign-out.
    #expect(P.transition(from: .available(accountID: "A"), to: .temporarilyUnavailable, lastKnownAccountID: "A", hadKnownAccount: true)
      == nil)
  }
}

struct SyncAvailabilityStateTests {
  @Test
  func evaluate() {
    typealias S = SyncAvailabilityState
    #expect(S.evaluate(account: .available(accountID: "A"), isNetworkReachable: true) == .available)
    #expect(S.evaluate(account: .available(accountID: "A"), isNetworkReachable: false) == .offline)
    #expect(S.evaluate(account: .noAccount, isNetworkReachable: true) == .signedOut)
    #expect(S.evaluate(account: .noAccount, isNetworkReachable: false) == .signedOut)
    #expect(S.evaluate(account: .restricted, isNetworkReachable: true) == .iCloudUnavailable(.restricted))
    #expect(S.evaluate(account: .temporarilyUnavailable, isNetworkReachable: true) == .iCloudUnavailable(.temporarilyUnavailable))
    #expect(S.evaluate(account: .couldNotDetermine, isNetworkReachable: true) == .iCloudUnavailable(.couldNotDetermine))
    #expect(S.evaluate(account: .couldNotDetermine, isNetworkReachable: false) == .offline)
  }

  static let allStates: [SyncAvailabilityState] = [
    .unknown, .available, .resuming, .offline, .signedOut,
    .iCloudUnavailable(.restricted), .iCloudUnavailable(.temporarilyUnavailable),
    .iCloudUnavailable(.couldNotDetermine),
    .disabled(.localStoreUnavailable), .disabled(.deviceIdentityUnavailable),
  ]

  @Test(arguments: allStates, [true, false])
  func statusIsNeverBlocking(_ state: SyncAvailabilityState, hasEverHadAccount: Bool) {
    let summary = SyncStatusSummary(
      state: state, pendingChangeCount: 3, lastSuccessfulSync: nil, hasEverHadAccount: hasEverHadAccount
    )
    #expect(summary.isBlocking == false)
    #expect(!summary.message.defaultText.isEmpty)
  }

  @Test
  func unavailableMessagesReassureLocalUseContinues() {
    for message in [SyncStatusSummary.Message.offline, .signedOut, .neverSignedIn, .restricted,
                    .temporarilyUnavailable, .couldNotDetermine] {
      let text = message.defaultText
      #expect(text.contains("Pulse") || text.contains("library"), "\(message)")
    }
  }
}

struct SyncFailureKindTests {
  @Test
  func classifiesErrors() {
    #expect(SyncFailureKind(classifying: SyncFailureKind.accountUnavailable) == .accountUnavailable)
    #expect(SyncFailureKind(classifying: URLError(.notConnectedToInternet)) == .networkUnavailable)
    #expect(SyncFailureKind(classifying: URLError(.timedOut)) == .networkUnavailable)
    if case .other = SyncFailureKind(classifying: URLError(.badServerResponse)) {} else {
      Issue.record("badServerResponse should not look like offline")
    }
    struct Unexpected: Error {}
    if case .other = SyncFailureKind(classifying: Unexpected()) {} else {
      Issue.record("unknown errors are .other")
    }
  }
}

struct SyncAvailabilityPersistenceTests {
  @Test
  func snapshotRoundTripsThroughJSONFile() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SyncAvailabilityTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let persistence = JSONFileSyncAvailabilityPersistence(
      fileURL: dir.appendingPathComponent("nested/sync-availability.json")
    )
    #expect(persistence.load() == nil)

    let snapshot = SyncAvailabilitySnapshot(
      lastKnownAccountID: "A",
      hasEverHadAccount: true,
      lastSuccessfulSync: Date(timeIntervalSince1970: 1_000)
    )
    persistence.save(snapshot)
    #expect(persistence.load() == snapshot)
  }
}
