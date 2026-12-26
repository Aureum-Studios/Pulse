import Foundation
import ReaderPresentation
import SwiftData
import SyncStore
import Testing
@testable import SyncStoreReader

/// AUR-50: the Saved lists and the reader's library writes over in-memory SwiftData.
@MainActor
struct SyncStoreReaderTests {
  @MainActor
  struct Fixture {
    let container: ModelContainer
    let context: ModelContext
    let library: SyncStoreReaderLibrary
    let readState: LibraryMutationsReadState
    let widget = ChangeCount()
    let feed: Feed

    init() throws {
      container = try SyncStoreSchema.makeModelContainer(inMemory: true)
      context = ModelContext(container)
      library = SyncStoreReaderLibrary(context: context)
      readState = LibraryMutationsReadState(LibraryMutations(context: context, libraryChanges: widget))
      feed = Feed(normalizedURL: "https://example.com/feed", title: "Example", customTitle: nil)
      context.insert(feed)
      for id in ["a", "b", "c"] {
        context.insert(
          Item(id: id, title: "Item \(id)", link: "https://example.com/\(id)", contentHTML: "<p>\(id)</p>", feed: feed))
      }
      try context.save()
    }

    func ids(_ list: SavedList) throws -> [String] { try SavedQueries.rows(list, in: context).map(\.id) }

    /// A fresh context on the same store: proves the write was saved, not just staged.
    func reopened() -> SyncStoreReaderLibrary { SyncStoreReaderLibrary(context: ModelContext(container)) }
  }

  /// Counts `LibraryMutations`' change notifications (the Today widget's hook).
  actor ChangeCount: LibraryChangeObserving {
    var value = 0
    func libraryDidChange() { value += 1 }
  }

  let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func starredAndReadLaterAreIndependent() throws {
    let f = try Fixture()
    try f.library.setStarred(true, itemID: "a", at: t0)
    try f.library.setSavedForLater(true, itemID: "b", at: t0)
    try f.library.setStarred(true, itemID: "c", at: t0)
    try f.library.setSavedForLater(true, itemID: "c", at: t0)
    #expect(try Set(f.ids(.starred)) == ["a", "c"])
    #expect(try Set(f.ids(.readLater)) == ["b", "c"])

    // Removing from Read Later (story 62) leaves Starred alone, and the reverse.
    try f.library.setSavedForLater(false, itemID: "c", at: t0)
    #expect(try f.ids(.readLater) == ["b"])
    #expect(try Set(f.ids(.starred)) == ["a", "c"])
    try f.library.setStarred(false, itemID: "a", at: t0)
    #expect(try f.ids(.starred) == ["c"])
    #expect(try f.ids(.readLater) == ["b"])
    #expect(try f.reopened().article(id: "c")?.isStarred == true)
    #expect(try f.reopened().article(id: "c")?.isSavedForLater == false)
  }

  @Test func savedListsShowMostRecentlyKeptFirstAndSkipMissingItems() throws {
    let f = try Fixture()
    try f.library.setStarred(true, itemID: "a", at: t0)
    try f.library.setStarred(true, itemID: "b", at: t0.addingTimeInterval(60))
    try f.library.setStarred(true, itemID: "ghost", at: t0.addingTimeInterval(120))
    #expect(try f.ids(.starred) == ["b", "a"])
    let row = try #require(try SavedQueries.rows(.starred, in: f.context).first)
    #expect(row.title == "Item b")
    #expect(row.sourceName == "Example")
    #expect(row.isRead == false)
  }

  @Test func articleSnapshotsTheStoredItem() throws {
    let f = try Fixture()
    f.feed.customTitle = "My Example"
    try f.context.save()
    let article = try #require(try f.library.article(id: "a"))
    #expect(article.title == "Item a")
    #expect(article.sourceName == "My Example")
    #expect(article.link == URL(string: "https://example.com/a"))
    #expect(article.contentHTML == "<p>a</p>")
    #expect(!article.isRead && !article.isStarred && !article.isSavedForLater)
    #expect(try f.library.article(id: "missing") == nil)
  }

  @Test func articleLinkIsTrimmedBeforeBecomingAURL() throws {
    let f = try Fixture()
    let item = try #require(try SavedQueries.item("a", in: f.context))
    item.link = "  https://example.com/a\n"
    try f.context.save()
    #expect(try f.library.article(id: "a")?.link == URL(string: "https://example.com/a"))
  }

  @Test func readStateRespectsMarkAllReadWatermarks() throws {
    let f = try Fixture()
    _ = f.feed.advanceMarkAllRead(to: .now.addingTimeInterval(60))
    try f.context.save()
    #expect(try f.library.article(id: "a")?.isRead == true)
  }

  @Test func readAndUnreadAreSavedThroughLibraryMutations() async throws {
    let f = try Fixture()
    try await f.readState.setRead(true, itemID: "a", at: t0)
    #expect(try f.reopened().article(id: "a")?.isRead == true)
    try await f.readState.setRead(false, itemID: "a", at: t0.addingTimeInterval(1))
    #expect(try f.reopened().article(id: "a")?.isRead == false)
    // LibraryMutations told its observer (the Today widget) after each save.
    #expect(await f.widget.value == 2)
  }

  @Test func everySavedWriteTellsTheApp() async throws {
    let f = try Fixture()
    @MainActor final class Counter { var value = 0 }
    let changes = Counter()
    let library = SyncStoreReaderLibrary(context: f.context, didChangeLibrary: { changes.value += 1 })
    let readState = LibraryMutationsReadState(
      LibraryMutations(context: f.context, libraryChanges: NoLibraryChangeObserver()),
      didChangeLibrary: { changes.value += 1 })
    try library.setStarred(true, itemID: "a", at: t0)
    try library.setSavedForLater(true, itemID: "a", at: t0)
    try library.setTextSize(1.2)
    try await readState.setRead(true, itemID: "a", at: t0)
    #expect(changes.value == 4)
  }

  @Test func textSizeIsStoredInSettings() throws {
    let f = try Fixture()
    #expect(try f.library.storedTextSize() == Settings.defaultTextSize)
    try f.library.setTextSize(1.3)
    #expect(try f.reopened().storedTextSize() == 1.3)
    #expect(try SyncStoreSchema.existingSettings(in: f.context)?.textSize == 1.3)
  }

  @Test func readerSessionEndToEndOverTheStore() async throws {
    let f = try Fixture()
    let context = try #require(
      ReaderPagingContext(source: .starred, orderedItemIDs: ["a", "b"], openedItemID: "a"))
    let session = ReaderSession(context: context, library: f.library, readState: f.readState)
    await session.open()
    #expect(session.article?.isRead == true)
    session.toggleSave()
    #expect(try f.ids(.readLater) == ["a"])
    #expect(try f.ids(.starred).isEmpty)
    await session.toggleRead()
    #expect(try f.reopened().article(id: "a")?.isRead == false)
  }
}
