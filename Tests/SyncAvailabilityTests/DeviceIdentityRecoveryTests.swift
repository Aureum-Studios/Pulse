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

/// Records the order of engine calls, for account-switch safety through recovery.
@MainActor
private final class OrderEngine: SyncRoundRunning {
  var log: [String] = []
  var failRebaseline = false
  func captureLocalChanges() throws -> Int { log.append("capture"); return 0 }
  func runSyncRound() async throws { log.append("round") }
  func pendingChangeCount() throws -> Int { 0 }
  func prepareForDifferentAccount() throws {
    log.append("rebaseline")
    if failRebaseline { throw SaveFailed() }
  }
}

/// Account provider whose `answer` is held until the test releases it.
private final class GatedAccountStatusProvider: CloudAccountStatusProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var released: Bool
  private var askCount = 0
  let answer: CloudAccountStatus

  init(_ answer: CloudAccountStatus = .couldNotDetermine, released: Bool = false) {
    self.answer = answer
    self.released = released
  }

  /// Times `accountStatus()` was called.
  var calls: Int {
    lock.lock()
    defer { lock.unlock() }
    return askCount
  }

  /// Callers currently awaiting `accountStatus()`.
  var waiting: Int {
    lock.lock()
    defer { lock.unlock() }
    return waiters.count
  }

  func accountStatus() async -> CloudAccountStatus {
    countCall()
    await withCheckedContinuation { continuation in
      lock.lock()
      if released {
        lock.unlock()
        continuation.resume()
        return
      }
      waiters.append(continuation)
      lock.unlock()
    }
    return answer
  }

  private func countCall() {
    lock.lock()
    askCount += 1
    lock.unlock()
  }

  func release() {
    lock.lock()
    released = true
    let waiters = waiters
    self.waiters = []
    lock.unlock()
    waiters.forEach { $0.resume() }
  }
}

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
      for word in ["relaunch", "quit", "restart", "reopen", "close", "kill", "launch again", "open pulse again"] {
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

  /// r1 B1: `syncNow()` recovers through the same path, so it ends in a real round, not `.unknown`.
  @Test
  func syncNowThatSavesTheIDTurnsSyncBackOn() async {
    let recovery = IdentityRecovery(failuresLeft: 1)
    let controller = disabledController(recovery, inert: RoundCountingEngine())
    await controller.start()
    #expect(controller.state == .disabled(.deviceIdentityUnavailable))

    await controller.syncNow()

    #expect(controller.disabledReason == nil)
    #expect(controller.state == .available)
    #expect(controller.accountStatus == .available(accountID: "A"))
    #expect(recovery.healedEngine.rounds == 1)
    #expect(controller.localOnlyNotice == nil)
  }

  /// r1 B2: an account check that started on the placeholder and answers after another trigger
  /// recovered must not switch the recovered session back off.
  @Test(.timeLimit(.minutes(1)))
  func latePlaceholderAccountAnswerAfterRecoveryIsDropped() async throws {
    let recovery = IdentityRecovery(failuresLeft: 1)
    let placeholder = GatedAccountStatusProvider()
    let controller = SyncAvailabilityController(
      accountStatusProvider: placeholder,
      engine: RoundCountingEngine(),
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: recovery.recover
    )
    let launch = Task { await controller.start() }  // attempt 1 fails, then awaits the placeholder
    try await eventually { placeholder.waiting == 1 }

    await controller.retryDisabledSync()  // attempt 2 recovers and syncs
    #expect(controller.state == .available)

    placeholder.release()
    await launch.value

    #expect(controller.state == .available)
    #expect(controller.accountStatus == .available(accountID: "A"))
    #expect(recovery.healedEngine.rounds == 1)
  }

  /// r2 B3: `confirmSyncRound()` (OnboardingGate, first run) asks the account too. A placeholder
  /// answer it started awaiting before another trigger recovered must not switch sync back off.
  @Test(.timeLimit(.minutes(1)))
  func confirmSyncRoundDropsALatePlaceholderAnswerAfterRecovery() async throws {
    let recovery = IdentityRecovery(failuresLeft: 0)
    let placeholder = GatedAccountStatusProvider(.couldNotDetermine)
    let controller = SyncAvailabilityController(
      accountStatusProvider: placeholder,
      engine: RoundCountingEngine(),
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: recovery.recover
    )
    let gate = Task { (try? await controller.confirmSyncRound()) != nil }  // awaits the placeholder
    try await eventually { placeholder.waiting == 1 }

    await controller.retryDisabledSync()  // foreground Try Again: recovers, one round
    #expect(controller.state == .available)

    placeholder.release()
    let confirmed = await gate.value

    #expect(controller.state == .available)
    #expect(controller.accountStatus == .available(accountID: "A"))
    #expect(confirmed, "the onboarding round failed after a successful recovery")
  }

  /// r2 O8: when `confirmSyncRound()` drops the placeholder's answer before the recovered
  /// provider has answered anyone, it asks the recovered provider once and confirms its round.
  @Test(.timeLimit(.minutes(1)))
  func confirmSyncRoundAsksTheRecoveredProviderWhenItsAnswerWasDropped() async throws {
    let healed = RoundCountingEngine()
    let placeholder = GatedAccountStatusProvider(.couldNotDetermine)
    let recovered = GatedAccountStatusProvider(.available(accountID: "A"))
    let controller = SyncAvailabilityController(
      accountStatusProvider: placeholder,
      engine: RoundCountingEngine(),
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: {
        RecoveredSyncSession(engine: healed, accountStatusProvider: recovered)
      }
    )
    let gate = Task { (try? await controller.confirmSyncRound()) != nil }
    try await eventually { placeholder.waiting == 1 }
    let tryAgain = Task { await controller.retryDisabledSync() }  // recovers, awaits the new provider
    try await eventually { recovered.waiting == 1 }

    placeholder.release()  // stale answer dropped; the gate asks the recovered provider
    try await eventually { recovered.waiting == 2 }
    recovered.release()
    await tryAgain.value
    let confirmed = await gate.value

    #expect(confirmed)
    #expect(controller.state == .available)
    #expect(healed.rounds >= 1)
    #expect(placeholder.calls == 1, "the replaced provider was asked again")
    #expect(recovered.calls == 2, "exactly one re-ask")
  }

  /// r3 O11: no re-ask when another trigger already applied the recovered provider's answer.
  @Test(.timeLimit(.minutes(1)))
  func confirmSyncRoundDoesNotReaskWhenTheRecoveredStatusIsAlreadyKnown() async throws {
    let healed = RoundCountingEngine()
    let placeholder = GatedAccountStatusProvider(.couldNotDetermine)
    let recovered = GatedAccountStatusProvider(.available(accountID: "A"), released: true)
    let controller = SyncAvailabilityController(
      accountStatusProvider: placeholder,
      engine: RoundCountingEngine(),
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: {
        RecoveredSyncSession(engine: healed, accountStatusProvider: recovered)
      }
    )
    let gate = Task { (try? await controller.confirmSyncRound()) != nil }
    try await eventually { placeholder.waiting == 1 }
    await controller.retryDisabledSync()  // applies .available, one round
    placeholder.release()

    #expect(await gate.value)
    #expect(recovered.calls == 1, "re-asked although the status was known")
    #expect(placeholder.calls == 1)
  }

  /// r3 O11: a healthy session's `confirmSyncRound()` asks the provider exactly once.
  @Test
  func healthyConfirmSyncRoundAsksTheProviderOnce() async throws {
    let provider = GatedAccountStatusProvider(.available(accountID: "A"), released: true)
    let engine = RoundCountingEngine()
    let controller = SyncAvailabilityController(accountStatusProvider: provider, engine: engine)

    try await controller.confirmSyncRound()

    #expect(provider.calls == 1)
    #expect(engine.rounds == 1)
  }

  /// Recovery into a different Apple ID than the last synced one rebaselines before any round.
  @Test
  func recoveryIntoADifferentAccountRebaselinesBeforeSyncing() async {
    let healed = OrderEngine()
    let controller = SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.couldNotDetermine),
      engine: OrderEngine(),
      persistence: InMemorySyncAvailabilityPersistence(
        SyncAvailabilitySnapshot(lastKnownAccountID: "A", hasEverHadAccount: true)),
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: {
        RecoveredSyncSession(
          engine: healed, accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "B")))
      }
    )
    await controller.retryDisabledSync()

    #expect(healed.log == ["rebaseline", "round"])
    #expect(controller.lastKnownAccountID == "B")
    #expect(controller.lastTransition == .switchedAccounts(from: "A", to: "B"))
  }

  /// A failed rebaseline after recovery never syncs into the new account on stale state.
  @Test
  func recoveryWithAFailedRebaselineNeverSyncsIntoTheNewAccount() async {
    let healed = OrderEngine()
    healed.failRebaseline = true
    let persistence = InMemorySyncAvailabilityPersistence(
      SyncAvailabilitySnapshot(lastKnownAccountID: "A", hasEverHadAccount: true))
    let controller = SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.couldNotDetermine),
      engine: OrderEngine(),
      persistence: persistence,
      disabledReason: .deviceIdentityUnavailable,
      recoverDisabledSession: {
        RecoveredSyncSession(
          engine: healed, accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "B")))
      }
    )
    await controller.retryDisabledSync()
    #expect(!healed.log.contains("round"))
    #expect(controller.lastKnownAccountID == "A")
    #expect(persistence.load()?.lastKnownAccountID == "A")

    healed.failRebaseline = false
    await controller.syncNow()
    #expect(healed.log == ["rebaseline", "rebaseline", "round"])
    #expect(controller.lastKnownAccountID == "B")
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
