import Foundation
import OSLog
import SwiftData
import SyncStore

/// Opens the on-device library (AUR-69, AUR-72). No fallback: if the persistent store can't be
/// opened the error is logged and rethrown, and the app shows `LibraryLoadErrorView` (with Retry)
/// instead of running on a temporary in-memory store whose changes would silently be lost.
enum StoreOpener {
  static func openStore(
    logger: Logger,
    makeContainer: () throws -> ModelContainer = { try SyncStoreSchema.makeModelContainer() }
  ) throws -> ModelContainer {
    do {
      return try makeContainer()
    } catch {
      logger.error("Library store failed to open: \(error, privacy: .private)")
      throw error
    }
  }
}
