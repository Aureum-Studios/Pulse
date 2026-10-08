import Foundation
import SwiftData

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

  /// Fetch-or-insert the singleton Settings row (`id == Settings.singletonID`).
  @MainActor
  public static func settings(in context: ModelContext) throws -> Settings {
    let singletonID = Settings.singletonID
    var descriptor = FetchDescriptor<Settings>(
      predicate: #Predicate { $0.id == singletonID }
    )
    descriptor.fetchLimit = 1
    if let existing = try context.fetch(descriptor).first {
      return existing
    }
    let created = Settings()
    context.insert(created)
    return created
  }
}
