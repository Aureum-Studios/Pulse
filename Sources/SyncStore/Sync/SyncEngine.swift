import Foundation
import SwiftData

public enum SyncEngineError: Error, Equatable, Sendable {
  /// `sync()` was called while a previous call on the same engine was still running.
  case syncAlreadyInProgress
}

/// Keeps one device's SwiftData library in sync with every other device through a ``SyncTransport``.
///
/// Local-first: the SwiftData models stay the source of truth for the UI; the engine only reads
/// them to capture edits and writes merged remote state back. Per synced record it keeps a shadow
/// (``SyncShadow``) holding the last merged per-field stamps, which is what makes per-field
/// last-writer-wins possible without timestamp columns on every model.
///
/// A sync round is: capture local edits → fetch remote changes → capture again (edits made while
/// fetching) → merge each remote record into its shadow and apply the result locally → restore
/// any kept (starred/saved) item that is missing locally from its synced reference → save
/// (shadows + models + change token in one save) → post-apply ``FolderMergeStep`` (AUR-67): merge
/// folders whose names match ignoring case and spacing into one, whether created on separate
/// devices or by renaming a folder into a taken name (also on a single device); the losers become
/// forwarding tombstones via ``FolderRecord/mergedInto``; capture what that and any redirected late
/// edits changed → push everything the cloud may lack.
/// Any failure leaves captured edits pending, so the next round resumes without loss; that is how
/// working offline or signed out of iCloud degrades gracefully.
@MainActor
public final class SyncEngine {
  /// What one ``sync()`` round did.
  public struct Report: Equatable, Sendable {
    /// Records fetched from the transport.
    public var fetched: Int
    /// Fetched records that changed this device's state.
    public var applied: Int
    /// Records pushed to the transport.
    public var pushed: Int
  }

  let context: ModelContext
  private let transport: any SyncTransport
  private let capture: SyncChangeCapture
  private let now: @Sendable () -> Date
  /// The round currently running, so ``joinOrRunSyncRound()`` can wait for it (AUR-43).
  private var inFlightRound: Task<Report, any Error>?

  /// Whether a ``sync()`` round is running right now.
  public var isSyncRoundInFlight: Bool { inFlightRound != nil }

  /// - Parameters:
  ///   - deviceID: Stable, unique per installation (used for deterministic tie-breaks). Persist it
  ///     somewhere that is not restored onto other devices from backups.
  ///   - now: Clock used to stamp edits whose model doesn't record when they happened.
  public init(
    context: ModelContext,
    transport: any SyncTransport,
    deviceID: String,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.context = context
    self.transport = transport
    self.now = now
    self.capture = SyncChangeCapture(stamper: SyncStamper(deviceID: deviceID, now: now))
  }

  /// Stamps local edits made since the last capture and queues them for push. Cheap; call it right
  /// after user edits so stamps reflect when the edit happened rather than when the next sync runs.
  /// Returns the number of records that changed.
  @discardableResult
  public func captureLocalChanges() throws -> Int {
    let shadows = SyncShadowStore(context: context)
    let local = try LocalLibrarySnapshot.read(from: context)
    let changes = capture.changedRecords(
      local: local, shadows: SyncShadowSet(try shadows.allRecords()), watermarkCeiling: watermarkCeiling())
    for record in changes {
      try shadows.save(record, needsPush: true)
    }
    try context.save()
    return changes.count
  }

  /// Runs one full sync round (see type docs). Safe to call repeatedly; a round with nothing new
  /// on either side applies and pushes nothing.
  @discardableResult
  public func sync() async throws -> Report {
    guard inFlightRound == nil else { throw SyncEngineError.syncAlreadyInProgress }
    let round = Task { try await self.runRound() }
    inFlightRound = round
    defer { inFlightRound = nil }
    return try await withTaskCancellationHandler {
      try await round.value
    } onCancel: {
      round.cancel()
    }
  }

  /// Waits for the round already in flight, or runs a new one if none is. Unlike ``sync()`` it
  /// never throws ``SyncEngineError/syncAlreadyInProgress``: an overlapping caller gets the running
  /// round's outcome (AUR-43, so the onboarding check can't fail just because launch sync is busy).
  @discardableResult
  public func joinOrRunSyncRound() async throws -> Report {
    if let round = inFlightRound {
      return try await round.value
    }
    return try await sync()
  }

  private func runRound() async throws -> Report {
    let shadows = SyncShadowStore(context: context)
    try captureLocalChanges()
    let changes = try await transport.fetchChanges(since: try shadows.changeToken())
    // Edits made while the fetch was in flight must be captured before remote state overwrites them.
    try captureLocalChanges()

    let applied = try mergeAndApply(changes.records, shadows: shadows)
    let applier = LocalModelApplier(context: context)
    try applier.restoreMissingKeptItems(from: try shadows.itemStateRecords())
    try applier.reconcileWatermarks(from: shadows, ceiling: watermarkCeiling())
    try shadows.setChangeToken(changes.token)
    try context.save()
    // Post-apply reconciliation: one folder per name (AUR-67).
    try FolderMergeStep(
      context: context, shadows: shadows, stamper: capture.stamper,
      captureLocalChanges: { try self.captureLocalChanges() }
    ).run()

    let pending = try shadows.pendingRecords()
    if !pending.isEmpty {
      try await transport.push(pending)
      try shadows.markPushed(pending)
      try context.save()
    }
    return Report(fetched: changes.records.count, applied: applied, pushed: pending.count)
  }

  /// This device's `MaxRegister.ceiling(now:)`: the highest watermark it treats as plausible.
  private func watermarkCeiling() -> Date {
    MaxRegister.ceiling(now: now())
  }

  /// Merges remote records into the shadows and applies the ones that changed local state.
  /// A shadow stays pending when the merge kept fields the remote copy lacks.
  private func mergeAndApply(_ remoteRecords: [SyncRecord], shadows: SyncShadowStore) throws -> Int {
    var changed: [SyncRecord] = []
    let parentsFirst = remoteRecords.sorted { $0.key.kind.applyRank < $1.key.kind.applyRank }
    for remote in parentsFirst {
      let current = try shadows.record(for: remote.key)
      let merged: SyncRecord
      if let current {
        merged = try current.merged(with: remote)
      } else {
        merged = remote
      }
      try shadows.save(merged, needsPush: merged != remote)
      if merged != current {
        changed.append(merged)
      }
    }
    guard !changed.isEmpty else { return 0 }

    let folderForwards = try shadows.folderForwards()
    // AUR-67: late renames of merged-away folders resolve into the survivor's record by stamp.
    for survivor in try shadows.forwardLateRenames(in: changed, forwards: folderForwards) {
      changed.removeAll { $0.key == survivor.key }
      changed.append(survivor)
    }
    let membershipShadows = try shadows.membershipRecords()
    try LocalModelApplier(context: context).apply(
      changed, membershipShadows: membershipShadows, folderForwards: folderForwards)
    return changed.count
  }
}
