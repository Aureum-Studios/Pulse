import CloudKit
import Foundation
import OSLog
import SwiftData
import SyncAvailability
import SyncStore

/// Composition root for sync (AUR-69): SwiftData store, `SyncEngine`, and the
/// `SyncAvailabilityController` that gates it and drives the local-only notice.
@MainActor
struct SyncComposition {
  let modelContainer: ModelContainer
  let controller: SyncAvailabilityController

  /// Set `PULSE_CLOUDKIT` in `SWIFT_ACTIVE_COMPILATION_CONDITIONS` only together with the
  /// iCloud/CloudKit entitlement: `CKContainer` traps without it. Without it the app is local-only.
  static var cloudKitEntitled: Bool {
    #if PULSE_CLOUDKIT
      true
    #else
      false
    #endif
  }

  init() {
    let logger = Logger(subsystem: "studios.aureum.pulse", category: "sync")
    let modelContainer: ModelContainer
    do {
      modelContainer = try SyncStoreSchema.makeModelContainer()
    } catch {
      // Keep the app usable rather than crash; nothing is persisted this session.
      logger.error("Persistent store unavailable, using in-memory store: \(error, privacy: .public)")
      modelContainer = try! SyncStoreSchema.makeModelContainer(inMemory: true)
    }
    self.modelContainer = modelContainer

    var arguments: [String] = []
    #if DEBUG
      arguments = ProcessInfo.processInfo.arguments
    #endif
    let source = CloudAccountSource.resolve(cloudKitEntitled: Self.cloudKitEntitled, arguments: arguments)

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

    let support = URL.applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)
    let engine = SyncEngine(
      context: modelContainer.mainContext,
      transport: transport,
      deviceID: Self.deviceID(in: support)
    )
    controller = SyncAvailabilityController(
      accountStatusProvider: accountProvider,
      engine: engine,
      persistence: JSONFileSyncAvailabilityPersistence(
        fileURL: support.appending(path: "availability.json"))
    )
  }

  /// Stable per installation, excluded from backups so a restored device gets its own ID.
  private static func deviceID(in directory: URL) -> String {
    let url = directory.appending(path: "device-id")
    if let data = try? Data(contentsOf: url), let id = String(data: data, encoding: .utf8), !id.isEmpty {
      return id
    }
    let id = UUID().uuidString
    var resourceURL = url
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try Data(id.utf8).write(to: url, options: .atomic)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try resourceURL.setResourceValues(values)
    } catch {
      // Best effort: an unsaved ID only means a new one next launch (a tie-break key).
    }
    return id
  }
}

/// Transport for builds without CloudKit. Unreachable in practice (no round runs without an
/// available account); throws rather than pretending to sync.
private struct UnavailableSyncTransport: SyncTransport {
  struct Unavailable: Error {}
  func push(_ records: [SyncRecord]) async throws { throw Unavailable() }
  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet { throw Unavailable() }
}
