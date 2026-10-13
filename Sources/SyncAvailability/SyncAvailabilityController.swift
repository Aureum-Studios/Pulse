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

  @ObservationIgnored private let accountStatusProvider: any CloudAccountStatusProviding
  @ObservationIgnored private let engine: any SyncRoundRunning
  @ObservationIgnored private let persistence: any SyncAvailabilityPersisting
  @ObservationIgnored private let now: @Sendable () -> Date
  /// Set by the host when sync must stay off for this session (AUR-69).
  public let disabledReason: SyncDisabledReason?

  /// The engine reported the network unreachable although the reachability monitor did not.
  /// Cleared by the next reachability update or ``syncNow()``.
  @ObservationIgnored private var transportReportedOffline = false
  /// A switch to this account was detected but the engine has not been rebaselined yet.
  @ObservationIgnored private var pendingRebaselineAccountID: String?
  @ObservationIgnored private var isSyncing = false
  @ObservationIgnored private var needsAnotherPass = false

  public init(
    accountStatusProvider: any CloudAccountStatusProviding,
    engine: any SyncRoundRunning,
    persistence: any SyncAvailabilityPersisting = InMemorySyncAvailabilityPersistence(),
    isNetworkReachable: Bool = true,
    disabledReason: SyncDisabledReason? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.disabledReason = disabledReason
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

  /// Call at launch, on `CKAccountChanged`, and when returning to the foreground.
  public func refreshAccountStatus() async {
    let latest = await accountStatusProvider.accountStatus()
    await apply(accountStatus: latest)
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
    // A disabled session must not stamp edits (e.g. with a throwaway device ID); the next
    // healthy launch captures them from the store.
    guard disabledReason == nil else { return }
    do {
      try engine.captureLocalChanges()
    } catch {
      lastFailure = SyncFailureKind(classifying: error)
    }
    refreshPendingCount()
    await syncIfPossible()
  }

  /// Explicit retry (pull-to-refresh, foreground, timer).
  public func syncNow() async {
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

  // MARK: - Account handling

  private func apply(accountStatus latest: CloudAccountStatus) async {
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
    await syncIfPossible()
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

  private func syncIfPossible() async {
    guard baseState().canSync else {
      recomputeState()
      return
    }
    if isSyncing {
      needsAnotherPass = true
      return
    }
    isSyncing = true
    defer {
      isSyncing = false
      refreshPendingCount()
      recomputeState()
    }

    repeat {
      needsAnotherPass = false
      guard baseState().canSync, rebaselineIfNeeded() else { break }
      state = .resuming
      do {
        try await engine.runSyncRound()
        lastSuccessfulSync = now()
        lastFailure = nil
        persist()
      } catch {
        handle(error)
        break
      }
      refreshPendingCount()
    } while needsAnotherPass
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
