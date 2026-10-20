import Foundation
import Observation

/// Decides when the sync engine may run, reacts to iCloud account changes without ever deleting
/// local data, and publishes a non-blocking status for Settings.
///
/// Local-first contract (SPEC § Sync, AUR-26):
/// - Never in the local write path. The app saves to SwiftData, then calls
///   ``localChangesDidOccur()``; that never throws and never waits for iCloud.
/// - Offline, iCloud unavailable, or signed out only pause sync rounds. Edits stay pending in the
///   engine and are pushed when sync resumes (reconnect, account returns, explicit retry).
/// - Account changes go through ``CloudAccountChangePolicy``, which has no delete action.
@MainActor
@Observable
public final class SyncAvailabilityController {
  public private(set) var state: SyncAvailabilityState = .unknown
  public private(set) var pendingChangeCount = 0
  public private(set) var lastSuccessfulSync: Date?
  public private(set) var lastKnownAccountID: String?
  public private(set) var hasEverHadAccount: Bool
  public private(set) var lastTransition: CloudAccountTransition?
  public private(set) var lastFailure: SyncFailureKind?
  public private(set) var accountStatus: CloudAccountStatus?
  public private(set) var isNetworkReachable: Bool

  /// Non-blocking summary for the Settings "iCloud Sync" row.
  public var status: SyncStatusSummary {
    SyncStatusSummary(
      state: state,
      pendingChangeCount: pendingChangeCount,
      lastSuccessfulSync: lastSuccessfulSync,
      hasEverHadAccount: hasEverHadAccount
    )
  }

  /// Non-blocking local-only-mode notice (AUR-45), or `nil` when sync is usable, only
  /// transiently unavailable, or the user dismissed the notice for the current reason.
  public var localOnlyNotice: LocalOnlyModeNotice? {
    guard let notice = LocalOnlyModeNotice(summary: status) else { return nil }
    return notice.message == dismissedLocalOnlyMessage ? nil : notice
  }

  /// Reason the user last dismissed the local-only notice for, persisted across launches
  /// (AUR-69). A different reason shows the notice again; signing in to iCloud clears it.
  public private(set) var dismissedLocalOnlyMessage: SyncStatusSummary.Message?

  /// Hide the current local-only notice until its reason changes or the user signs in.
  public func dismissLocalOnlyNotice() {
    guard let notice = localOnlyNotice else { return }
    dismissedLocalOnlyMessage = notice.message
    persist()
  }

  @ObservationIgnored private var accountStatusProvider: any CloudAccountStatusProviding
  @ObservationIgnored private var engine: any SyncRoundRunning
  @ObservationIgnored private let persistence: any SyncAvailabilityPersisting
  @ObservationIgnored private let now: @Sendable () -> Date
  /// Set by the host when sync must stay off (AUR-69); cleared once
  /// ``recoverDisabledSession`` fixes the problem (AUR-76).
  public private(set) var disabledReason: SyncDisabledReason?
  /// Re-attempts what disabled sync (AUR-76), e.g. saving the device sync ID; throws while it's
  /// still broken. Called once per trigger (``retryDisabledSync()``, ``refreshAccountStatus()``,
  /// ``syncNow()``), never in a loop; a success is always followed by the launch-style account
  /// check, and a round when sync can run.
  @ObservationIgnored private let recoverDisabledSession: (@MainActor () throws -> RecoveredSyncSession)?
  /// Bumped when recovery swaps the engine and account provider, so an account answer from the
  /// replaced provider that arrives afterwards is dropped (AUR-76; see
  /// ``currentSessionAccountStatus()``, the only place the provider is asked).
  @ObservationIgnored private var sessionGeneration = 0

  /// The engine reported the network unreachable although the reachability monitor did not.
  /// Cleared by the next reachability update or ``syncNow()``.
  @ObservationIgnored private var transportReportedOffline = false
  /// A switch to this account was detected but the engine has not been rebaselined yet.
  @ObservationIgnored private var pendingRebaselineAccountID: String?
  @ObservationIgnored private var isSyncing = false
  @ObservationIgnored private var needsAnotherPass = false
  /// ``confirmSyncRound()`` callers waiting for the running pass to finish (AUR-43).
  @ObservationIgnored private var passWaiters: [CheckedContinuation<PassResult, Never>] = []

  /// Outcome of one ``runPass()``: success if any round in it succeeded.
  private typealias PassResult = Result<Void, SyncFailureKind>

  public init(
    accountStatusProvider: any CloudAccountStatusProviding,
    engine: any SyncRoundRunning,
    persistence: any SyncAvailabilityPersisting = InMemorySyncAvailabilityPersistence(),
    isNetworkReachable: Bool = true,
    disabledReason: SyncDisabledReason? = nil,
    recoverDisabledSession: (@MainActor () throws -> RecoveredSyncSession)? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.disabledReason = disabledReason
    self.recoverDisabledSession = recoverDisabledSession
    self.accountStatusProvider = accountStatusProvider
    self.engine = engine
    self.persistence = persistence
    self.isNetworkReachable = isNetworkReachable
    self.now = now
    let snapshot = persistence.load() ?? SyncAvailabilitySnapshot()
    self.lastKnownAccountID = snapshot.lastKnownAccountID
    self.hasEverHadAccount = snapshot.hasEverHadAccount
    self.lastSuccessfulSync = snapshot.lastSuccessfulSync
    self.dismissedLocalOnlyMessage = snapshot.dismissedLocalOnlyMessage
  }

  // MARK: - Inputs

  /// Call at launch.
  public func start() async {
    refreshPendingCount()
    await refreshAccountStatus()
  }

  /// Call at launch, on `CKAccountChanged`, and when returning to the foreground. A disabled
  /// session first retries what disabled it (AUR-76).
  public func refreshAccountStatus() async {
    recoverIfDisabled()
    guard let latest = await currentSessionAccountStatus() else { return }
    await apply(accountStatus: latest)
  }

  /// The provider's answer, or `nil` when recovery replaced the provider while it was awaited
  /// (AUR-76): an answer from a superseded session is never applied.
  private func currentSessionAccountStatus() async -> CloudAccountStatus? {
    let generation = sessionGeneration
    let latest = await accountStatusProvider.accountStatus()
    return generation == sessionGeneration ? latest : nil
  }

  /// Confirms one sync round through this controller, the single round scheduler (AUR-43).
  /// If a pass is already running (launch, reconnect, an edit), waits for it and reports its
  /// outcome; otherwise runs one now (resolving the account status first if ``start()`` hasn't).
  /// Throws the pass's ``SyncFailureKind`` when no round succeeded, including when sync is
  /// currently impossible (offline, no iCloud). Never runs a round concurrently with another.
  ///
  /// Cancellation: a joined caller shares the running pass. Cancelling the task that owns that
  /// pass cancels the round for every joiner too; they get the resulting failure (so
  /// `OnboardingGate` shows onboarding).
  public func confirmSyncRound() async throws {
    if accountStatus == nil, !isSyncing {
      // Before `start()`: resolve the account without starting a pass from here. A pass may
      // start while this awaits (e.g. `start()` itself); the check below then joins it.
      var latest = await currentSessionAccountStatus()
      if latest == nil, accountStatus == nil, !isSyncing {
        // A recovery dropped the placeholder's answer and nobody has the new provider's yet: ask
        // it once (recovery happens at most once, so this can't repeat). `!isSyncing` is defensive:
        // a pass needs a known account status, so it can't be running while that is still nil.
        latest = await currentSessionAccountStatus()
      }
      if let latest {
        await apply(accountStatus: latest, runSync: false)
      }
    }
    // No suspension between this check and either branch, so exactly one applies.
    if isSyncing {
      return try await joinRunningPass().get()
    }
    try await runPass().get()
  }

  /// Callers currently waiting on the running pass (tests use it to join deterministically).
  var joinedWaiterCount: Int { passWaiters.count }

  private func joinRunningPass() async -> PassResult {
    await withCheckedContinuation { passWaiters.append($0) }
  }

  /// Feed from a reachability monitor (`NWPathMonitor` on Apple platforms).
  public func setNetworkReachable(_ reachable: Bool) async {
    transportReportedOffline = false
    let changed = reachable != isNetworkReachable
    isNetworkReachable = reachable
    recomputeState()
    if reachable, changed || pendingChangeCount > 0 {
      await syncIfPossible()
    }
  }

  /// Call after saving local edits. Captures them in the engine (local-only, always works) and
  /// syncs now if possible; otherwise they stay pending until sync resumes.
  public func localChangesDidOccur() async {
    // A disabled session must not stamp edits (e.g. with a throwaway device ID); the first round
    // after recovery (AUR-76) or the next healthy launch captures them from the store.
    guard disabledReason == nil else { return }
    do {
      try engine.captureLocalChanges()
    } catch {
      lastFailure = SyncFailureKind(classifying: error)
    }
    refreshPendingCount()
    await syncIfPossible()
  }

  /// Try Again for a session the host disabled (AUR-76): one attempt to fix it, then, if that
  /// worked, the same account check and round as at launch. No-op when sync isn't disabled.
  public func retryDisabledSync() async {
    guard disabledReason != nil else { return }
    await refreshAccountStatus()
  }

  /// Explicit retry (pull-to-refresh, foreground, timer).
  public func syncNow() async {
    // One recovery path for every trigger: recover, then check the account as at launch.
    if disabledReason != nil {
      await retryDisabledSync()
      return
    }
    transportReportedOffline = false
    recomputeState()
    await syncIfPossible()
  }

  /// Consumes platform signal streams until they finish or the task is cancelled.
  /// On Apple platforms see `monitorPlatformSignals()`.
  public func monitor(accountChanges: AsyncStream<Void>, reachability: AsyncStream<Bool>) async {
    async let accounts: Void = consumeAccountChanges(accountChanges)
    async let network: Void = consumeReachability(reachability)
    _ = await (accounts, network)
  }

  private func consumeAccountChanges(_ changes: AsyncStream<Void>) async {
    for await _ in changes {
      await refreshAccountStatus()
    }
  }

  private func consumeReachability(_ updates: AsyncStream<Bool>) async {
    for await reachable in updates {
      await setNetworkReachable(reachable)
    }
  }

  // MARK: - Disabled-session recovery (AUR-76)

  /// One attempt; on failure the session stays disabled until the next trigger.
  private func recoverIfDisabled() {
    guard disabledReason != nil, let recoverDisabledSession else { return }
    guard let session = try? recoverDisabledSession() else { return }
    engine = session.engine
    accountStatusProvider = session.accountStatusProvider
    sessionGeneration += 1
    // Resolve the account against the new provider as at launch, not as a transition from the
    // placeholder status the disabled session used.
    accountStatus = nil
    disabledReason = nil
    refreshPendingCount()
    recomputeState()
  }

  // MARK: - Account handling

  private func apply(accountStatus latest: CloudAccountStatus, runSync: Bool = true) async {
    let previous = accountStatus
    accountStatus = latest
    if latest.isAvailable { dismissedLocalOnlyMessage = nil }

    if let transition = CloudAccountChangePolicy.transition(
      from: previous,
      to: latest,
      lastKnownAccountID: lastKnownAccountID,
      hadKnownAccount: hasEverHadAccount
    ) {
      lastTransition = transition
      let actions = CloudAccountChangePolicy.actions(for: transition)
      assert(actions.contains(.keepLocalData), "Account changes must never drop local data")
      // Any newer transition supersedes a rebaseline that hasn't happened yet.
      pendingRebaselineAccountID = nil
      if actions.contains(.rebaselineForNewAccount), let newAccountID = latest.accountID {
        pendingRebaselineAccountID = newAccountID
      }
    }

    if latest.isAvailable {
      hasEverHadAccount = true
      // Remember the account only once the engine is rebaselined for it, so a failed
      // rebaseline is retried (also after relaunch) instead of syncing on a stale token.
      if pendingRebaselineAccountID == nil, let accountID = latest.accountID {
        lastKnownAccountID = accountID
      }
    }
    // On sign-out `lastKnownAccountID` is kept, so the same account signing back in resumes
    // rather than being treated as a different account.

    persist()
    recomputeState()
    if runSync {
      await syncIfPossible()
    }
  }

  private func rebaselineIfNeeded() -> Bool {
    guard let target = pendingRebaselineAccountID else { return true }
    do {
      try engine.prepareForDifferentAccount()
    } catch {
      lastFailure = SyncFailureKind(classifying: error)
      return false
    }
    pendingRebaselineAccountID = nil
    lastKnownAccountID = target
    persist()
    refreshPendingCount()
    return true
  }

  // MARK: - Sync loop

  private func baseState() -> SyncAvailabilityState {
    if let disabledReason { return .disabled(disabledReason) }
    guard let accountStatus else { return .unknown }
    return SyncAvailabilityState.evaluate(
      account: accountStatus,
      isNetworkReachable: isNetworkReachable && !transportReportedOffline
    )
  }

  private func recomputeState() {
    state = isSyncing && baseState().canSync ? .resuming : baseState()
  }

  /// Runs a pass now, or asks the running pass to go round again.
  private func syncIfPossible() async {
    // Never enter runPass() while a pass runs, whatever canSync says (r4 B4): the running pass
    // re-checks availability before each round, so here we only flag or refresh the state.
    if isSyncing {
      if baseState().canSync {
        needsAnotherPass = true
      } else {
        recomputeState()
      }
      return
    }
    await runPass()
  }

  /// Runs a pass (rounds until nothing asked for another) and returns its result: success if any
  /// round in it succeeded. The caller must have checked that no pass is running.
  @discardableResult
  private func runPass() async -> PassResult {
    guard baseState().canSync else {
      recomputeState()
      return .failure(unavailableFailure())
    }
    precondition(!isSyncing, "runPass() while a pass is running")
    isSyncing = true
    var result: PassResult = .failure(.other("no round ran"))
    defer {
      isSyncing = false
      refreshPendingCount()
      recomputeState()
      let waiters = passWaiters
      passWaiters = []
      waiters.forEach { $0.resume(returning: result) }
    }

    repeat {
      needsAnotherPass = false
      guard baseState().canSync else {
        result = result.keepingSuccess(orFailingWith: unavailableFailure())
        break
      }
      guard rebaselineIfNeeded() else {
        result = result.keepingSuccess(orFailingWith: lastFailure ?? .other("rebaseline failed"))
        break
      }
      state = .resuming
      do {
        try await engine.runSyncRound()
        lastSuccessfulSync = now()
        lastFailure = nil
        persist()
        result = .success(())
      } catch {
        handle(error)
        result = result.keepingSuccess(orFailingWith: SyncFailureKind(classifying: error))
        break
      }
      refreshPendingCount()
    } while needsAnotherPass
    return result
  }

  /// Why sync can't run right now, for ``confirmSyncRound()`` callers.
  private func unavailableFailure() -> SyncFailureKind {
    accountStatus?.isAvailable == true ? .networkUnavailable : .accountUnavailable
  }

  private func handle(_ error: any Error) {
    let failure = SyncFailureKind(classifying: error)
    lastFailure = failure
    switch failure {
    case .networkUnavailable:
      transportReportedOffline = true
    case .accountUnavailable:
      // Wait for the next account refresh (CKAccountChanged / foreground) instead of retrying
      // CloudKit on every edit. Pending edits stay queued in the engine.
      accountStatus = .temporarilyUnavailable
    case .other:
      break
    }
  }

  private func refreshPendingCount() {
    if let count = try? engine.pendingChangeCount() {
      pendingChangeCount = count
    }
  }

  private func persist() {
    persistence.save(
      SyncAvailabilitySnapshot(
        lastKnownAccountID: lastKnownAccountID,
        hasEverHadAccount: hasEverHadAccount,
        lastSuccessfulSync: lastSuccessfulSync,
        dismissedLocalOnlyMessage: dismissedLocalOnlyMessage
      )
    )
  }
}

/// AUR-43: `OnboardingGate` confirms its round through the controller, so it shares the one
/// scheduler with launch / reconnect / edit-triggered passes instead of racing them.
extension SyncAvailabilityController: SyncRoundConfirming {}

extension Result where Success == Void, Failure == SyncFailureKind {
  /// A pass that already had a successful round stays successful; otherwise it fails with `failure`.
  fileprivate func keepingSuccess(orFailingWith failure: SyncFailureKind) -> Self {
    if case .success = self { return self }
    return .failure(failure)
  }
}
