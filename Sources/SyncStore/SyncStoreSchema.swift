import Foundation
import SwiftData

/// Schema, container factory, and singleton ``Settings`` helpers.
///
/// The `ModelContext` helpers are nonisolated, so they work on the main actor or inside a
/// `@ModelActor` (for example, background refresh). Use them on the context's own actor.
public enum SyncStoreSchema {
  public static let models: [any PersistentModel.Type] = [
    Feed.self,
    Folder.self,
    Item.self,
    ItemState.self,
    Settings.self,
    SyncShadow.self,
    SyncCursor.self,
  ]

  public static func schema() -> Schema {
    Schema(models)
  }

  /// Factory for app and tests. Pass `inMemory: true` for isolated unit tests.
  ///
  /// SwiftData's built-in CloudKit mirroring is explicitly off (`cloudKitDatabase: .none`): sync
  /// goes only through `SyncEngine` + `CloudKitSyncTransport`. With the default `.automatic`, adding
  /// the app's iCloud/CloudKit entitlement would also turn on SwiftData's own mirroring of this
  /// store, which doesn't support our unique constraints and, on iCloud sign-out, can purge the
  /// mirrored local data. Local data must survive sign-out (AUR-26).
  public static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
    let configuration = ModelConfiguration(
      schema: schema(),
      isStoredInMemoryOnly: inMemory,
      cloudKitDatabase: .none
    )
    return try ModelContainer(for: schema(), configurations: [configuration])
  }

  /// Read-only lookup of the singleton Settings row. Never inserts.
  public static func existingSettings(in context: ModelContext) throws -> Settings? {
    let singletonID = Settings.singletonID
    var descriptor = FetchDescriptor<Settings>(
      predicate: #Predicate { $0.id == singletonID }
    )
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  /// Fetch-or-insert the singleton Settings row (`id == Settings.singletonID`).
  public static func settings(in context: ModelContext) throws -> Settings {
    if let existing = try existingSettings(in: context) {
      return existing
    }
    let created = Settings()
    context.insert(created)
    return created
  }

  /// Global mark-all-read through the singleton Settings row, inserting the row if needed.
  /// Same as ``Settings/advanceGlobalMarkAllRead(to:)``: grow-only, and `date` is the action time.
  @discardableResult
  public static func advanceGlobalMarkAllRead(in context: ModelContext, to date: Date) throws -> Date {
    try settings(in: context).advanceGlobalMarkAllRead(to: date)
  }
}
