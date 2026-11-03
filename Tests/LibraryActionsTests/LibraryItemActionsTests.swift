import Foundation
import ItemActions
import SwiftData
import SyncStore
import Testing
@testable import LibraryActions

// Apple platforms only (SwiftData). AUR-52 test seam "UI bulk + settings", store half: swipes and
// bulk actions from `ItemListModel` land in SyncStore's ItemState, and every list reads them back.
@MainActor
struct LibraryItemActionsTests {
  @Test func swipingStarOnASavedArticleShowsItInStarred() async throws {
    let container = try makeLibrary()
    let model = ItemListModel(mutations: makeEdits(container), now: { t0 })
    let saved = try entries(.savedForLater, in: container)
    #expect(saved.map(\.id) == ["a3"])

    await model.perform(.toggleStar, on: try #require(saved.first).row)

    #expect(try entries(.starred, in: container).map(\.id) == ["a2", "a3"])
    #expect(try entries(.savedForLater, in: container).first?.row.isStarred == true)
  }

  @Test func bulkHideConfirmsThenRemovesArticlesFromEveryList() async throws {
    let container = try makeLibrary()
    var changes = 0
    let model = ItemListModel(
      mutations: makeEdits(container), now: { t0 }, didChange: { changes += 1 })
    let rows = try entries(.allFollowing, in: container).map(\.row)
    model.beginSelecting()
    model.toggleSelection("a1")
    model.toggleSelection("b1")
    await model.request(.hide, rows: rows)
    #expect(try entries(.allFollowing, in: container).count == 4, "nothing hidden before confirming")

    await model.confirmPending(rows: rows)

    #expect(try entries(.allFollowing, in: container).map(\.id) == ["a2", "a3"])
    #expect(try entries(.folder("news"), in: container).map(\.id) == ["a2", "a3"])
    #expect(changes == 1)
    #expect(!model.isSelecting)
  }

  @Test func readSwipeGoesThroughLibraryMutationsSoTheWidgetHears() async throws {
    let container = try makeLibrary()
    let changes = LibraryChangeCounter()
    let model = ItemListModel(mutations: makeEdits(container, changes: changes), now: { t0 })
    let a1 = try #require(try entries(.allFollowing, in: container).first { $0.id == "a1" })

    await model.perform(.toggleRead, on: a1.row)

    #expect(try entries(.allFollowing, in: container).first { $0.id == "a1" }?.row.isRead == true)
    #expect(await changes.count == 1, "LibraryMutations tells libraryChanges after the save")
  }

  @Test func bulkHideGoesThroughLibraryMutationsOncePerArticle() async throws {
    let container = try makeLibrary()
    let changes = LibraryChangeCounter()
    let model = ItemListModel(mutations: makeEdits(container, changes: changes), now: { t0 })
    let rows = try entries(.allFollowing, in: container).map(\.row)
    model.beginSelecting()
    model.toggleSelection("a1")
    model.toggleSelection("b1")
    await model.request(.hide, rows: rows)
    #expect(await changes.count == 0, "nothing saved or announced before confirming")

    await model.confirmPending(rows: rows)

    #expect(try entries(.allFollowing, in: container).map(\.id) == ["a2", "a3"])
    #expect(await changes.count == 2)
  }

  @Test func starAndSaveStayOutsideLibraryMutations() async throws {
    let container = try makeLibrary()
    let changes = LibraryChangeCounter()
    let model = ItemListModel(mutations: makeEdits(container, changes: changes), now: { t0 })
    let b1 = try #require(try entries(.allFollowing, in: container).first { $0.id == "b1" })

    await model.perform(.toggleStar, on: b1.row)
    await model.perform(.toggleSave, on: b1.row)

    #expect(try entries(.starred, in: container).map(\.id).contains("b1"))
    #expect(try entries(.savedForLater, in: container).map(\.id).contains("b1"))
    #expect(await changes.count == 0, "LibraryMutations has no star/save; they don't notify the widget")
  }

  @Test func swipeReadAndUnreadPersistAndBeatAMarkAllReadWatermark() async throws {
    let container = try makeLibrary()
    let edits = makeEdits(container)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: container.mainContext, to: t0)
    try container.mainContext.save()
    #expect(try entries(.allFollowing, in: container).allSatisfy(\.row.isRead))

    try await edits.setRead(false, itemID: "a1", at: t0.addingTimeInterval(1))
    #expect(try entries(.allFollowing, in: container).first { $0.id == "a1" }?.row.isRead == false)

    try await edits.setRead(true, itemID: "a1", at: t0.addingTimeInterval(2))
    #expect(try entries(.allFollowing, in: container).first { $0.id == "a1" }?.row.isRead == true)
  }

  @Test func editsStampTheChangeDateForSync() async throws {
    let container = try makeLibrary()
    let edits = makeEdits(container)
    let when = t0.addingTimeInterval(42)
    try await edits.setSavedForLater(true, itemID: "b1", at: when)
    let state = try #require(
      try ModelContext(container).fetch(FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == "b1" })).first)
    #expect(state.isSavedForLater)
    #expect(state.savedForLaterChangedAt == when)
  }
}

@MainActor
struct LibraryItemRowsTests {
  @Test func scopesFilterAndSortNewestFirst() throws {
    let container = try makeLibrary()
    #expect(try entries(.allFollowing, in: container).map(\.id) == ["a1", "b1", "a2", "a3"])
    #expect(try entries(.feed(feedB), in: container).map(\.id) == ["b1"])
    #expect(try entries(.folder("news"), in: container).map(\.id) == ["a1", "a2", "a3"])
    #expect(try entries(.starred, in: container).map(\.id) == ["a2"])
    #expect(try entries(.savedForLater, in: container).map(\.id) == ["a3"])
  }

  @Test func entriesCarryTitleFeedAndFallbacks() throws {
    let container = try makeLibrary()
    let all = try entries(.allFollowing, in: container)
    let a1 = try #require(all.first { $0.id == "a1" })
    #expect(a1.title == "Article a1")
    #expect(a1.feedTitle == "Alpha")
    #expect(a1.date == t0)
    #expect(all.first { $0.id == "b1" }?.title == LibraryActionsCopy.untitled)
  }
}

@MainActor
struct LibrarySettingsTests {
  @Test func clearingCachedContentKeepsLibraryAndStarredContent() async throws {
    let container = try makeLibrary()
    let cache = SwiftDataCachedContent(context: container.mainContext)
    #expect(try await cache.cachedContentBytes() == 300)

    try await cache.clearCachedContent()

    let fresh = ModelContext(container)
    #expect(try await SwiftDataCachedContent(context: fresh).cachedContentBytes() == 200, "starred + saved keep content")
    #expect(try fresh.fetchCount(FetchDescriptor<Feed>()) == 2)
    #expect(try fresh.fetchCount(FetchDescriptor<Item>()) == 4)
    #expect(try entries(.starred, in: container).map(\.id) == ["a2"])
  }

  @Test func textSizeIsSavedOnTheGridAndInRange() throws {
    let container = try makeLibrary()
    let editor = ReadingSettingsEditor(context: container.mainContext)
    try editor.setTextSize(1.23)
    #expect(try SyncStoreSchema.existingSettings(in: ModelContext(container))?.textSize == 1.2)
    try editor.setTextSize(9)
    #expect(try SyncStoreSchema.existingSettings(in: ModelContext(container))?.textSize == 3.0)
  }
}
