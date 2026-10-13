import Foundation
import SwiftData
import SyncAvailability

/// Lets `SyncAvailabilityController` (AUR-26) gate sync rounds on iCloud/network availability and
/// handle account changes. Offline and signed-out edits need nothing extra here: captured edits
/// stay `needsPush` in their shadows until a push succeeds.
extension SyncEngine: SyncRoundRunning {
  public func runSyncRound() async throws {
    try await sync()
  }

  public func pendingChangeCount() throws -> Int {
    try context.fetchCount(FetchDescriptor<SyncShadow>(predicate: #Predicate { $0.needsPush }))
  }

  /// A different Apple ID signed in. The change token points into the previous account's zone,
  /// and `needsPush == false` only means the *previous* account has a record. Reset both so the
  /// next round fetches the new account from scratch, merges it, and pushes the whole library.
  /// Touches sync bookkeeping only (`SyncShadow.needsPush`, `SyncCursor.tokenData`), never user
  /// models.
  public func prepareForDifferentAccount() throws {
    for shadow in try context.fetch(FetchDescriptor<SyncShadow>()) {
      shadow.needsPush = true
    }
    for cursor in try context.fetch(FetchDescriptor<SyncCursor>()) {
      cursor.tokenData = nil
    }
    try context.save()
  }
}

/// AUR-43: `OnboardingGate` confirms through the running round when one is in flight.
extension SyncEngine: SyncRoundConfirming {
  public func confirmSyncRound() async throws {
    try await joinOrRunSyncRound()
  }
}
