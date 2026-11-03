import Foundation
import LibraryActions
import SwiftData
import SyncStore

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let feedA = "https://a.example/feed"
let feedB = "https://b.example/feed"

/// In-memory library: feed A (in folder "news") with a1 (newest) … a3, feed B with b1.
/// a2 starred, a3 saved for later. Shared by the LibraryActions suites.
@MainActor
func makeLibrary() throws -> ModelContainer {
  let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
  let context = container.mainContext
  let a = Feed(normalizedURL: feedA, title: "Alpha")
  let b = Feed(normalizedURL: feedB, title: "Beta")
  let folder = Folder(id: "news", name: "News", sortOrder: 0)
  context.insert(a)
  context.insert(b)
  context.insert(folder)
  a.folders.append(folder)
  for (index, id) in ["a1", "a2", "a3"].enumerated() {
    context.insert(
      Item(
        id: id, title: "Article \(id)", published: t0.addingTimeInterval(-Double(index) * 60),
        contentHTML: String(repeating: "x", count: 100), firstSeenAt: t0, feed: a))
  }
  context.insert(Item(id: "b1", title: nil, published: t0.addingTimeInterval(-30), firstSeenAt: t0, feed: b))
  let starred = ItemState(itemID: "a2")
  starred.markStarred(true, at: t0)
  let saved = ItemState(itemID: "a3")
  saved.markSavedForLater(true, at: t0)
  context.insert(starred)
  context.insert(saved)
  try context.save()
  return container
}

/// What a list shows for `scope`, read through a fresh context (i.e. what was saved).
@MainActor
func entries(_ scope: LibraryItemScope, in container: ModelContainer) throws -> [LibraryItemEntry] {
  let context = ModelContext(container)
  return LibraryItemRows.entries(
    items: try context.fetch(FetchDescriptor<Item>()),
    states: try context.fetch(FetchDescriptor<ItemState>()),
    settings: try SyncStoreSchema.existingSettings(in: context),
    scope: scope)
}

/// Counts `libraryDidChange()` calls, i.e. saves that went through `LibraryMutations`.
actor LibraryChangeCounter: LibraryChangeObserving {
  private(set) var count = 0
  func libraryDidChange() async { count += 1 }
}

/// The list's write path as the app builds it: read and hide through `LibraryMutations`.
@MainActor
func makeEdits(_ container: ModelContainer, changes: any LibraryChangeObserving = NoLibraryChangeObserver()) -> ItemStateEdits {
  ItemStateEdits(
    mutations: LibraryMutations(context: container.mainContext, libraryChanges: changes),
    context: container.mainContext)
}
