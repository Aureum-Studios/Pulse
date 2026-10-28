import FeedManagement
import Foundation
import OPMLService
import Testing

/// AUR-51: folders CRUD (stories 23–26), rename + folder memberships (17, 25), OPML import summary
/// and export (30–34) through the model.
@MainActor
struct FeedManagementModelTests {
  let library = FakeFeedLibrary()
  let tech = ManagedFolder(id: "tech", name: "Tech", sortOrder: 0)
  let feed = ManagedFeed(id: "https://a.example/feed", title: "A", customTitle: nil, folderIDs: ["tech"])

  // MARK: Folders

  @Test func newFolderIsCreatedAndTheSheetCloses() {
    let model = FeedManagementModel(library: library)
    model.showNewFolder()
    model.saveFolderName("News")
    #expect(library.calls == [.createFolder("News")])
    #expect(model.sheet == nil)
  }

  @Test func aRejectedNameKeepsTheSheetWithItsMessage() {
    library.folderError = FolderEditFailure.nameTaken(existingName: "Tech")
    let model = FeedManagementModel(library: library)
    model.showNewFolder()
    model.saveFolderName("tech")
    #expect(model.sheet == .newFolder)
    #expect(model.folderNameError == FeedManagementCopy.message(for: .nameTaken(existingName: "Tech")))
    model.folderNameDidChange()
    #expect(model.folderNameError == nil)
  }

  @Test func renameTargetsTheFolderShown() {
    let model = FeedManagementModel(library: library)
    model.showRename(tech)
    model.saveFolderName("Technology")
    #expect(library.calls == [.renameFolder(id: "tech", name: "Technology")])
    #expect(model.sheet == nil)
  }

  @Test func deleteAsksFirst() {
    let model = FeedManagementModel(library: library)
    model.requestDelete(tech)
    #expect(library.calls.isEmpty)
    #expect(model.folderPendingDeletion == tech)
    model.confirmDelete()
    #expect(library.calls == [.deleteFolder("tech")])
    #expect(model.folderPendingDeletion == nil)
  }

  @Test func aFailedDeleteShowsAnAlert() {
    library.writeError = CocoaLikeError()
    let model = FeedManagementModel(library: library)
    model.requestDelete(tech)
    model.confirmDelete()
    #expect(model.alertMessage == FeedManagementCopy.saveFailed)
  }

  // MARK: Feeds

  @Test func editingAFeedWritesOnlyWhatChanged() {
    let model = FeedManagementModel(library: library)
    model.showEdit(feed)
    model.saveFeed(feed, name: " Mine ", folderIDs: ["tech"])
    #expect(library.calls == [.renameFeed(id: feed.id, name: "Mine")])
    #expect(model.sheet == nil)
  }

  @Test func aFeedCanJoinSeveralFolders() {
    let model = FeedManagementModel(library: library)
    model.showEdit(feed)
    model.saveFeed(feed, name: "", folderIDs: ["tech", "news"])
    #expect(library.calls == [.setFolders(["tech", "news"], feed: feed.id)])
  }

  @Test func clearingTheNameRevertsToTheFeedsTitle() {
    let renamed = ManagedFeed(id: feed.id, title: "A", customTitle: "Mine", folderIDs: [])
    #expect(renamed.displayName == "Mine")
    let model = FeedManagementModel(library: library)
    model.saveFeed(renamed, name: "  ", folderIDs: [])
    #expect(library.calls == [.renameFeed(id: feed.id, name: "")])
  }

  @Test func aFailedFeedSaveKeepsTheSheet() {
    library.writeError = CocoaLikeError()
    let model = FeedManagementModel(library: library)
    model.showEdit(feed)
    model.saveFeed(feed, name: "Mine", folderIDs: [])
    #expect(model.sheet == .editFeed(feed))
    #expect(model.alertMessage == FeedManagementCopy.saveFailed)
  }

  // MARK: OPML

  @Test func importShowsTheSummary() async {
    var summary = OPMLImportSummary()
    summary.addedFeeds = ["https://a.example/feed", "https://b.example/feed"]
    summary.skippedEntries = [.init(normalizedURL: "https://c.example/feed", name: "C", reason: .alreadySubscribed)]
    summary.foldersCreated = 1
    library.importResult = .success(summary)
    let model = FeedManagementModel(library: library, pickOPML: { .success(Data("opml".utf8)) })
    model.startImport()
    await model.pendingImport?.value
    #expect(library.calls == [.importOPML(Data("opml".utf8))])
    guard case .importSummary(let copy) = model.sheet else {
      Issue.record("no summary")
      return
    }
    #expect(copy.counts.map(\.value) == ["2", "1", "0"])
    #expect(copy.counts.map(\.key) == ["added", "skipped", "failed"])
    #expect(copy.folders.map(\.value) == ["1"])
    #expect(copy.skipped.map(\.label) == ["C"])
  }

  @Test func aFileThatIsNotOPMLShowsWhy() async {
    library.importResult = .failure(.notOPML)
    let model = FeedManagementModel(library: library)
    await model.importOPML(.success(Data("<html/>".utf8)))
    #expect(model.sheet == nil)
    #expect(model.alertTitle == FeedManagementCopy.importFailedTitle)
    #expect(model.alertMessage == FeedManagementCopy.message(forImportError: OPMLError.notOPML))
  }

  @Test func anUnreadableFileIsNeverImported() async {
    let model = FeedManagementModel(library: library)
    await model.importOPML(.failure(CocoaLikeError()))
    #expect(library.calls.isEmpty)
    #expect(model.alertMessage == FeedManagementCopy.message(forImportError: CocoaLikeError()))
  }

  @Test func aCancelledPickDoesNothing() async {
    let model = FeedManagementModel(library: library, pickOPML: { nil })
    model.startImport()
    await model.pendingImport?.value
    #expect(library.calls.isEmpty)
    #expect(model.sheet == nil)
  }

  @Test func withoutAnInjectedPickTheFileImporterOpens() {
    let model = FeedManagementModel(library: library)
    model.startImport()
    #expect(model.isImportingOPML)
  }

  @Test func exportWritesTheCurrentLibraryToANamedOPMLFile() async throws {
    library.exportData = Data("<opml version=\"2.0\"/>".utf8)
    let model = FeedManagementModel(library: library)
    let file = model.exportFile
    #expect(file.filename.hasSuffix(".opml"))
    let url = try await file.write()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    #expect(url.lastPathComponent == file.filename)
    #expect(try Data(contentsOf: url) == library.exportData)
    #expect(library.calls == [.exportOPML])
  }

  @Test func libraryListsFoldersInOrderAndFeedsByName() {
    let library = ManagedLibrary(
      feeds: [
        ManagedFeed(id: "z", title: "zeta", customTitle: nil, folderIDs: ["b"]),
        ManagedFeed(id: "a", title: "Zed", customTitle: "Alpha", folderIDs: []),
      ],
      folders: [ManagedFolder(id: "b", name: "B", sortOrder: 2), ManagedFolder(id: "a", name: "A", sortOrder: 1)])
    #expect(library.feeds.map(\.displayName) == ["Alpha", "zeta"])
    #expect(library.folders.map(\.name) == ["A", "B"])
    #expect(library.feeds(in: "b").map(\.id) == ["z"])
  }
}

struct CocoaLikeError: Error {}
