import CloudKit
import Foundation
import OSLog
import SwiftData
import SyncAvailability
import SyncStore

/// Composition root for sync (AUR-69). Wiring only: policies live in `StoreOpener`,
/// `DeviceIdentityStore`, `CloudAccountSource` and `SyncLifecycle`.
@MainActor
final class SyncComposition {
  let modelContainer: ModelContainer
  let controller: SyncAvailabilityController
  /// Single owner of `start()` + monitoring; every window calls `activate()`.
  let lifecycle: SyncLifecycle

  /// Set `PULSE_CLOUDKIT` in `SWIFT_ACTIVE_COMPILATION_CONDITIONS` only together with the
  /// iCloud/CloudKit entitlement: `CKContainer` traps without it. Without it the app is local-only.
  static var cloudKitEntitled: Bool {
    #if PULSE_CLOUDKIT
      true
    #else
      false
    #endif
  }

  /// Placeholder for a session without a persisted device ID. Such a session is always
  /// `.deviceIdentityUnavailable`, and a disabled controller never captures or syncs, so this value
  /// is never written into stamps or synced registers.
  static let inertDeviceID = "pulse.inert-device-id"

  init() {
    let logger = Logger(subsystem: "studios.aureum.pulse", category: "sync")
    let supportDirectory = URL.applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)

    let store = StoreOpener.openStore(logger: logger)
    modelContainer = store.container

    var deviceID: String?
    do {
      deviceID = try DeviceIdentityStore(directory: supportDirectory).loadOrCreate()
    } catch {
      logger.error("Device sync ID couldn't be persisted; sync off this session: \(error, privacy: .private)")
    }

    let disabledReason: SyncDisabledReason? =
      store.isTemporary ? .localStoreUnavailable : deviceID == nil ? .deviceIdentityUnavailable : nil

    var arguments: [String] = []
    #if DEBUG
      arguments = ProcessInfo.processInfo.arguments
    #endif
    let source = CloudAccountSource.resolve(cloudKitEntitled: Self.cloudKitEntitled, arguments: arguments)

    let accountProvider: any CloudAccountStatusProviding
    let transport: any SyncTransport
    switch source {
    case .cloudKit where disabledReason == nil:
      accountProvider = CloudKitAccountStatusProvider()
      transport = CloudKitSyncTransport(container: .default())
    case .cloudKit:
      accountProvider = FixedCloudAccountStatusProvider(.couldNotDetermine)
      transport = UnavailableSyncTransport()
    case .fixed(let status):
      // Never touches CKContainer. A fixed status is never `.available`, so no round runs.
      accountProvider = FixedCloudAccountStatusProvider(status)
      transport = UnavailableSyncTransport()
    }

    let engine = SyncEngine(
      context: modelContainer.mainContext,
      transport: transport,
      deviceID: deviceID ?? Self.inertDeviceID
    )
    // A temporary store's session state must not overwrite what the real store's sessions saved.
    let persistence: any SyncAvailabilityPersisting =
      store.isTemporary
      ? InMemorySyncAvailabilityPersistence()
      : JSONFileSyncAvailabilityPersistence(fileURL: supportDirectory.appending(path: "availability.json"))
    controller = SyncAvailabilityController(
      accountStatusProvider: accountProvider,
      engine: engine,
      persistence: persistence,
      disabledReason: disabledReason
    )
    lifecycle = SyncLifecycle(controller: controller)
  }
}

/// Transport for sessions that can't use CloudKit. Unreachable in practice (no round runs without
/// an available account and an enabled session); throws rather than pretending to sync.
private struct UnavailableSyncTransport: SyncTransport {
  struct Unavailable: Error {}
  func push(_ records: [SyncRecord]) async throws { throw Unavailable() }
  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet { throw Unavailable() }
}
