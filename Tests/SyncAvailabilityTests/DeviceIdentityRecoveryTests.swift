import Foundation
import Testing
@testable import SyncAvailability

/// AUR-76: a session that couldn't save its device sync ID recovers through Try Again (and an
/// automatic retry on foreground / account refresh), never through restarting Pulse.

@MainActor
private final class RoundCountingEngine: SyncRoundRunning {
  var captures = 0
  var rounds = 0
  func captureLocalChanges() throws -> Int { captures += 1; return 0 }
  func runSyncRound() async throws { rounds += 1 }
  func pendingChangeCount() throws -> Int { 0 }
  func prepareForDifferentAccount() throws {}
}

private struct SaveFailed: Error {}

/// Stand-in for `DeviceIdentityStore.loadOrCreate()` plus the host building a real session.
@MainActor
private final class IdentityRecovery {
  /// Attempts that fail before one succeeds; `Int.max` never succeeds.
  var failuresLeft: Int
  private(set) var attempts = 0
  let healedEngine = RoundCountingEngine()

  init(failuresLeft: Int) { self.failuresLeft = failuresLeft }

  func recover() throws -> RecoveredSyncSession {
    attempts += 1
    if failuresLeft > 0 {
      failuresLeft -= 1
      throw SaveFailed()
    }
    return RecoveredSyncSession(
      engine: healedEngine,
      accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "A")))
  }
}

@MainActor
struct DeviceIdentityRecoveryTests {
  private func disabledController(
    _ recovery: IdentityRecovery, inert: RoundCountingEngine
  ) -> SyncAvailabilityController {
    SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.couldNotDetermine),
      engine: inert,
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: recovery.recover
    )
  }

  /// (a) A failed save shows the new copy, with Try Again and no restart wording.
  @Test
  func failedSaveShowsCopyThatOffersTryAgainInsteadOfARestart() async {
    let recovery = IdentityRecovery(failuresLeft: .max)
    let controller = disabledController(recovery, inert: RoundCountingEngine())
    await controller.start()

    let notice = controller.localOnlyNotice
    #expect(controller.state == .disabled(.deviceIdentityUnavailable))
    #expect(notice?.text == SyncStatusSummary.Message.deviceIdentityUnavailable.defaultText)
    #expect(notice?.text == "Sync is off because Pulse couldn't save this device's sync ID. Your library stays on this device, and Pulse will try again automatically.")
    #expect(notice?.retryTitle == "Try Again")
  }

  /// Osniel: never ask the user to quit, kill, relaunch or restart; Try Again is the way back.
  @Test(arguments: SyncStatusSummary.Message.allCases)
  func noStatusMessageTellsTheUserToRestartTheApp(_ message: SyncStatusSummary.Message) {
    let texts = [message.defaultText] + [LocalOnlyModeNotice(message: message)?.retryTitle].compactMap { $0 }
    for text in texts {
      for word in ["relaunch", "quit", "restart", "reopen", "close", "kill"] {
        #expect(!text.localizedCaseInsensitiveContains(word), "\(word) in \(text)")
      }
    }
  }

  @Test
  func onlyTheDeviceIdentityNoticeOffersTryAgain() {
    for message in LocalOnlyModeNotice.messages {
      let notice = LocalOnlyModeNotice(message: message)
      #expect((notice?.retryTitle != nil) == (message == .deviceIdentityUnavailable))
    }
  }

  /// (b) Try Again that saves the ID turns sync back on, with no relaunch.
  @Test
  func tryAgainThatSavesTheIDTurnsSyncBackOn() async {
    let recovery = IdentityRecovery(failuresLeft: 1)
    let inert = RoundCountingEngine()
    let controller = disabledController(recovery, inert: inert)
    await controller.start()
    #expect(controller.state == .disabled(.deviceIdentityUnavailable))

    await controller.retryDisabledSync()

    #expect(controller.disabledReason == nil)
    #expect(controller.state == .available)
    #expect(controller.localOnlyNotice == nil)
    #expect(recovery.healedEngine.rounds == 1)
    #expect(inert.rounds == 0)
    #expect(inert.captures == 0)

    await controller.localChangesDidOccur()
    #expect(recovery.healedEngine.captures == 1)
    #expect(inert.captures == 0)
  }

  /// Self-heal: the foreground / account refresh retries the save on its own.
  @Test
  func accountRefreshRetriesTheSaveAutomatically() async {
    let recovery = IdentityRecovery(failuresLeft: 1)
    let controller = disabledController(recovery, inert: RoundCountingEngine())
    await controller.start()
    #expect(controller.state == .disabled(.deviceIdentityUnavailable))

    await controller.refreshAccountStatus()

    #expect(controller.state == .available)
    #expect(recovery.healedEngine.rounds == 1)
  }

  /// (c) A retry that fails again stays off, doesn't crash, and makes one attempt per trigger.
  @Test
  func retryThatFailsAgainStaysOffWithoutLooping() async {
    let recovery = IdentityRecovery(failuresLeft: .max)
    let inert = RoundCountingEngine()
    let controller = disabledController(recovery, inert: inert)

    await controller.start()  // 1
    await controller.retryDisabledSync()  // 2
    await controller.retryDisabledSync()  // 3
    await controller.syncNow()  // 4
    await controller.localChangesDidOccur()  // edits never retry the save
    await controller.setNetworkReachable(true)  // nor does reachability

    #expect(recovery.attempts == 4)
    #expect(controller.state == .disabled(.deviceIdentityUnavailable))
    #expect(controller.localOnlyNotice?.message == .deviceIdentityUnavailable)
    #expect(inert.rounds == 0)
    #expect(inert.captures == 0)
  }

  @Test
  func healthySessionNeverAttemptsRecovery() async {
    let recovery = IdentityRecovery(failuresLeft: 0)
    let engine = RoundCountingEngine()
    let controller = SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "A")),
      engine: engine,
      recoverDisabledSession: recovery.recover
    )
    await controller.start()
    await controller.retryDisabledSync()
    await controller.syncNow()
    #expect(recovery.attempts == 0)
    #expect(engine.rounds == 2)
  }
}
