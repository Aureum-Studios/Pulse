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

  /// Placeholder for a session without a persisted device ID. Such a session is
  /// `.deviceIdentityUnavailable` until a retry saves the ID and swaps in a real engine (AUR-76);
  /// a disabled controller never captures or syncs, so this value is never written into stamps or
  /// synced registers.
  static let inertDeviceID = "pulse.inert-device-id"

  /// Throws when the library store can't be opened; the app then shows the data-load error
  /// screen (AUR-72) rather than a session on a temporary store.
  init() throws {
    let logger = Logger(subsystem: "studios.aureum.pulse", category: "sync")
    let environment = Self.environment()
    let supportDirectory = environment.supportDirectory

    #if DEBUG
      if let fixture = try UITestLibrary.makeContainer() {
        modelContainer = fixture
      } else {
        modelContainer = try StoreOpener.openStore(logger: logger)
      }
    #else
      modelContainer = try StoreOpener.openStore(logger: logger)
    #endif

    let source = environment.accountSource

    // Loads (or creates and saves) the device ID, then builds the session that uses it. Run at
    // launch and, while it fails, again on Try Again / foreground / account change (AUR-76).
    let identity = DeviceIdentityStore(directory: supportDirectory)
    let container = modelContainer
    let makeSession: @MainActor () throws -> RecoveredSyncSession = {
      do {
        return Self.session(deviceID: try identity.loadOrCreate(), source: source, container: container)
      } catch {
        logger.error("Device sync ID couldn't be persisted; sync off until a retry saves it: \(error, privacy: .private)")
        throw error
      }
    }

    let session: RecoveredSyncSession
    let disabledReason: SyncDisabledReason?
    if let healthy = try? makeSession() {
      session = healthy
      disabledReason = nil
    } else {
      // Placeholder until a retry saves the ID. It ignores a debug-forced status on purpose: a
      // disabled session reports `.disabled` whatever the account says.
      session = RecoveredSyncSession(
        engine: SyncEngine(
          context: modelContainer.mainContext, transport: UnavailableSyncTransport(), deviceID: Self.inertDeviceID),
        accountStatusProvider: FixedCloudAccountStatusProvider(.couldNotDetermine)
      )
      disabledReason = .deviceIdentityUnavailable
    }

    controller = SyncAvailabilityController(
      accountStatusProvider: session.accountStatusProvider,
      engine: session.engine,
      persistence: JSONFileSyncAvailabilityPersistence(fileURL: supportDirectory.appending(path: "availability.json")),
      disabledReason: disabledReason,
      recoverDisabledSession: makeSession
    )
    lifecycle = SyncLifecycle(controller: controller)
  }

  /// Chosen once per launch. The Debug UI-test fixture library gets an isolated environment (a
  /// fixed account status, a fresh scratch directory), so it never syncs under the developer's
  /// iCloud account or touches the real device ID and `Application Support/Sync`.
  private static func environment() -> SyncEnvironment {
    #if DEBUG
      let arguments = ProcessInfo.processInfo.arguments
      if UITestLibrary.isActive {
        return .isolated(
          arguments: arguments,
          scratchDirectory: URL.temporaryDirectory.appending(
            path: "PulseUITestLibrary-\(UUID().uuidString)", directoryHint: .isDirectory))
      }
    #else
      let arguments: [String] = []
    #endif
    return .live(cloudKitEntitled: cloudKitEntitled, arguments: arguments, applicationSupport: .applicationSupportDirectory)
  }

  /// Engine and account source for a session with a persisted device ID.
  private static func session(
    deviceID: String, source: CloudAccountSource, container: ModelContainer
  ) -> RecoveredSyncSession {
    let accountProvider: any CloudAccountStatusProviding
    let transport: any SyncTransport
    switch source {
    case .cloudKit:
      accountProvider = CloudKitAccountStatusProvider()
      transport = CloudKitSyncTransport(container: .default())
    case .fixed(let status):
      // Never touches CKContainer. A fixed status is never `.available`, so no round runs.
      accountProvider = FixedCloudAccountStatusProvider(status)
      transport = UnavailableSyncTransport()
    }
    return RecoveredSyncSession(
      engine: SyncEngine(context: container.mainContext, transport: transport, deviceID: deviceID),
      accountStatusProvider: accountProvider
    )
  }
}

/// Transport for sessions that can't use CloudKit. Unreachable in practice (no round runs without
/// an available account and an enabled session); throws rather than pretending to sync.
private struct UnavailableSyncTransport: SyncTransport {
  struct Unavailable: Error {}
  func push(_ records: [SyncRecord]) async throws { throw Unavailable() }
  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet { throw Unavailable() }
}
