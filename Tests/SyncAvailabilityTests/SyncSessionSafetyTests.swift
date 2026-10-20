import Foundation
import Testing
@testable import SyncAvailability

/// AUR-69 r3: a session whose local store or device identity is unusable must never sync, must
/// not stamp edits, and must tell the user; launching sync work is single-owner and idempotent.

@MainActor
private final class CountingEngine: SyncRoundRunning {
  var captures = 0
  var rounds = 0
  func captureLocalChanges() throws -> Int { captures += 1; return 0 }
  func runSyncRound() async throws { rounds += 1 }
  func pendingChangeCount() throws -> Int { 0 }
  func prepareForDifferentAccount() throws {}
}

@MainActor
struct DisabledSyncSessionTests {
  @Test(arguments: [SyncDisabledReason.deviceIdentityUnavailable])
  func disabledSessionNeverSyncsOrCapturesAndSurfacesTheReason(_ reason: SyncDisabledReason) async {
    let engine = CountingEngine()
    let controller = SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "A")),
      engine: engine,
      disabledReason: reason
    )
    await controller.start()
    await controller.localChangesDidOccur()
    await controller.setNetworkReachable(true)
    await controller.syncNow()

    #expect(engine.rounds == 0)
    #expect(engine.captures == 0)
    #expect(controller.state == .disabled(reason))
    #expect(!controller.state.canSync)
    #expect(controller.status.severity == .warning)
    #expect(controller.localOnlyNotice?.message == SyncStatusSummary.Message(disabledReason: reason))
  }

  @Test
  func enabledSessionStillSyncs() async {
    let engine = CountingEngine()
    let controller = SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.available(accountID: "A")), engine: engine)
    await controller.start()
    #expect(engine.rounds == 1)
  }

  @Test
  func disabledMessagesSayWhatHappensToTheUsersData() {
    let identity = SyncStatusSummary.Message.deviceIdentityUnavailable.defaultText
    #expect(identity.contains("Sync is off"))
    #expect(identity.contains("stays on this device"))
    #expect(LocalOnlyModeNotice.messages.contains(.deviceIdentityUnavailable))
  }

  /// AUR-72: the retained (persisted) message must not describe the removed temporary store.
  @Test
  func retiredLocalStoreMessageDoesNotClaimATemporaryStore() {
    let store = SyncStatusSummary.Message.localStoreUnavailable.defaultText
    #expect(!store.contains("won't be saved"))
    #expect(!store.localizedCaseInsensitiveContains("temporary"))
    // Never tells the user to restart the app (Osniel, AUR-72).
    for word in ["relaunch", "quit", "restart"] {
      #expect(!store.localizedCaseInsensitiveContains(word))
    }
    #expect(LocalOnlyModeNotice(message: .localStoreUnavailable) == nil)
  }
}

struct DeviceIdentityStoreTests {
  private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("aur69-id-\(UUID().uuidString)")
  }

  @Test
  func createsOnceThenReturnsTheSameID() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let first = try DeviceIdentityStore(directory: dir).loadOrCreate()
    let second = try DeviceIdentityStore(directory: dir).loadOrCreate()
    #expect(!first.isEmpty)
    #expect(first == second)
  }

  @Test
  func trimsWhitespaceOnRead() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("  device-123\n".utf8).write(to: dir.appendingPathComponent(DeviceIdentityStore.fileName))
    #expect(try DeviceIdentityStore(directory: dir).loadOrCreate() == "device-123")
  }

  @Test
  func blankFileIsReplacedByAPersistedID() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(" \n".utf8).write(to: dir.appendingPathComponent(DeviceIdentityStore.fileName))
    let id = try DeviceIdentityStore(directory: dir).loadOrCreate()
    #expect(!id.isEmpty)
    #expect(try DeviceIdentityStore(directory: dir).loadOrCreate() == id)
  }

  @Test
  func unwritableDirectoryThrowsInsteadOfReturningAnEphemeralID() throws {
    // A regular file where the directory should be: nothing can be created inside it.
    let blocker = tempDirectory()
    defer { try? FileManager.default.removeItem(at: blocker) }
    try Data("x".utf8).write(to: blocker)
    #expect(throws: (any Error).self) {
      try DeviceIdentityStore(directory: blocker.appendingPathComponent("Sync")).loadOrCreate()
    }
  }
}

@MainActor
struct SyncLifecycleTests {
  @Test
  func activatingFromSeveralWindowsRunsTheWorkOnce() async {
    var runs = 0
    let lifecycle = SyncLifecycle { runs += 1 }
    lifecycle.activate()
    lifecycle.activate()
    lifecycle.activate()
    await lifecycle.task?.value
    #expect(runs == 1)
    lifecycle.activate()
    await lifecycle.task?.value
    #expect(runs == 1)
  }

  @Test
  func notActivatedMeansNotStarted() {
    let lifecycle = SyncLifecycle { Issue.record("must not run before activate()") }
    #expect(lifecycle.task == nil)
  }
}
