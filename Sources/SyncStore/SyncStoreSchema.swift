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
  public static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
    let configuration = ModelConfiguration(
      schema: schema(),
      isStoredInMemoryOnly: inMemory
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
