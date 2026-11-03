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
/// edits changed → push everything the cloud may lack → once the round is over, tell
/// `libraryChanges` if remote changes were applied or the folder merge changed folders.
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
  private let libraryChanges: (any LibraryChangeObserving)?
  /// Whether a round is running (readable for tests).
  private(set) var isSyncing = false

  /// - Parameters:
  ///   - deviceID: Stable, unique per installation (used for deterministic tie-breaks). Persist it
  ///     somewhere that is not restored onto other devices from backups.
  ///   - now: Clock used to stamp edits whose model doesn't record when they happened.
  ///   - libraryChanges: Told at the end of a round that changed the library (AUR-55: the Today
  ///     widget follows reads, hides and mark-all-reads made on other devices).
  public init(
    context: ModelContext,
    transport: any SyncTransport,
    deviceID: String,
    now: @escaping @Sendable () -> Date = { Date() },
    libraryChanges: (any LibraryChangeObserving)? = nil
  ) {
    self.context = context
    self.transport = transport
    self.now = now
    self.libraryChanges = libraryChanges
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
  ///
  /// When the round changed the local library (remote changes applied, or the folder merge
  /// changed folders) it tells `libraryChanges` at the very end: after the push, with the round
  /// over (`isSyncing` false), and also when the push then failed, since the changes were saved
  /// (r3 B7).
  @discardableResult
  public func sync() async throws -> Report {
    guard !isSyncing else { throw SyncEngineError.syncAlreadyInProgress }
    isSyncing = true
    var libraryChanged = false
    let report: Report
    do {
      report = try await runRound(libraryChanged: &libraryChanged)
    } catch {
      isSyncing = false
      await notifyLibraryChanged(libraryChanged)
      throw error
    }
    isSyncing = false
    await notifyLibraryChanged(libraryChanged)
    return report
  }

  private func notifyLibraryChanged(_ changed: Bool) async {
    if changed, let libraryChanges { await libraryChanges.libraryDidChange() }
  }

  private func runRound(libraryChanged: inout Bool) async throws -> Report {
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
    libraryChanged = applied > 0
    // Post-apply reconciliation: one folder per name (AUR-67).
    let merged = try FolderMergeStep(
      context: context, shadows: shadows, stamper: capture.stamper,
      captureLocalChanges: { try self.captureLocalChanges() }
    ).run()
    libraryChanged = libraryChanged || !merged.isEmpty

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
