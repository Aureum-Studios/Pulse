import Foundation
import OSLog
import SwiftData
import SyncStore

/// Opens the on-device library with an explicit fallback policy (AUR-69).
///
/// If the persistent store can't be opened, the session runs on a temporary in-memory store so
/// the app stays usable, and the caller must surface that and keep sync off
/// (`SyncDisabledReason.localStoreUnavailable`): edits made now won't be saved. If even the
/// in-memory store can't be created there is nothing to run on, so the app stops with a clear
/// message rather than continuing in an undefined state.
enum StoreOpening {
  case persistent(ModelContainer)
  case temporary(ModelContainer)

  var container: ModelContainer {
    switch self {
    case .persistent(let container), .temporary(let container): container
    }
  }

  var isTemporary: Bool {
    if case .temporary = self { return true }
    return false
  }
}

enum StoreOpener {
  static func openStore(
    logger: Logger,
    makeContainer: (_ inMemory: Bool) throws -> ModelContainer = SyncStoreSchema.makeModelContainer(inMemory:)
  ) -> StoreOpening {
    do {
      return .persistent(try makeContainer(false))
    } catch {
      logger.error("Library store failed to open; using a temporary store, sync off: \(error, privacy: .private)")
    }
    do {
      return .temporary(try makeContainer(true))
    } catch {
      logger.fault("Temporary store failed to open: \(error, privacy: .private)")
      fatalError("Pulse couldn't create any library store.")
    }
  }
}
