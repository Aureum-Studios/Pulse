import Foundation
import SwiftData

public enum SyncStoreSchema {
  public static let models: [any PersistentModel.Type] = [
    Feed.self,
    Folder.self,
    Item.self,
    ItemState.self,
    Settings.self,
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
}
