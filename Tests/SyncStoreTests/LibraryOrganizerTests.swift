import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-51: rename a feed locally, folders create / rename / delete (delete keeps feeds), a feed in
/// several folders.
@MainActor
struct LibraryOrganizerTests {
  private let container: ModelContainer
  private let context: ModelContext

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
  }

  private func addFeed(_ url: String, title: String? = nil) throws {
    context.insert(Feed(normalizedURL: url, title: title))
    try context.save()
  }

  private func feed(_ url: String) throws -> Feed {
    try #require(try context.fetch(FetchDescriptor<Feed>()).first { $0.normalizedURL == url })
  }

  private func folders() throws -> [Folder] {
    try context.fetch(FetchDescriptor<Folder>()).sorted { $0.sortOrder < $1.sortOrder }
  }

  // MARK: Rename feed (story 17)

  @Test func renamingAFeedSetsItsCustomTitleAndKeepsTheFeedTitle() throws {
    try addFeed("https://a.example/feed", title: "Original")
    #expect(try LibraryOrganizer.renameFeed(normalizedURL: "https://a.example/feed", to: "  Mine ", in: context))
    let feed = try feed("https://a.example/feed")
    #expect(feed.customTitle == "Mine")
    #expect(feed.title == "Original")
    #expect(!context.hasChanges, "saved")
  }

  @Test func emptyNameOrTheFeedsOwnTitleClearsTheCustomTitle() throws {
    try addFeed("https://a.example/feed", title: "Original")
    try LibraryOrganizer.renameFeed(normalizedURL: "https://a.example/feed", to: "Mine", in: context)
    try LibraryOrganizer.renameFeed(normalizedURL: "https://a.example/feed", to: "   ", in: context)
    #expect(try feed("https://a.example/feed").customTitle == nil)
    try LibraryOrganizer.renameFeed(normalizedURL: "https://a.example/feed", to: "Mine", in: context)
    try LibraryOrganizer.renameFeed(normalizedURL: "https://a.example/feed", to: "Original", in: context)
    #expect(try feed("https://a.example/feed").customTitle == nil)
  }

  @Test func renamingAMissingFeedThrows() {
    #expect(throws: LibraryOrganizer.EditError.feedNotFound(normalizedURL: "https://nope.example/")) {
      try LibraryOrganizer.renameFeed(normalizedURL: "https://nope.example/", to: "X", in: context)
    }
  }

  // MARK: Folders (stories 23–26)

  @Test func createdFoldersGoLastWithATrimmedName() throws {
    context.insert(Folder(name: "Existing", sortOrder: 4))
    try context.save()
    let folder = try LibraryOrganizer.createFolder(named: "  Tech ", in: context)
    #expect(folder.name == "Tech")
    #expect(folder.sortOrder == 5)
    #expect(try folders().map(\.name) == ["Existing", "Tech"])
  }

  @Test func folderNamesMustBeNonEmptyAndUnique() throws {
    try LibraryOrganizer.createFolder(named: "Tech News", in: context)
    #expect(throws: LibraryOrganizer.EditError.emptyFolderName) {
      try LibraryOrganizer.createFolder(named: "  ", in: context)
    }
    #expect(throws: LibraryOrganizer.EditError.folderNameTaken(existingName: "Tech News")) {
      try LibraryOrganizer.createFolder(named: " tech   news", in: context)
    }
    #expect(try folders().count == 1)
  }

  @Test func renamingKeepsIdentityAndMembershipsAndAllowsRespelling() throws {
    try addFeed("https://a.example/feed")
    let folder = try LibraryOrganizer.createFolder(named: "tech", in: context)
    try LibraryOrganizer.setFolders([folder.id], forFeed: "https://a.example/feed", in: context)
    try LibraryOrganizer.renameFolder(id: folder.id, to: "Tech", in: context)
    let renamed = try #require(try folders().first)
    #expect(renamed.id == folder.id)
    #expect(renamed.name == "Tech")
    #expect(renamed.feeds.map(\.normalizedURL) == ["https://a.example/feed"])
  }

  @Test func renamingOntoAnotherFoldersNameThrows() throws {
    try LibraryOrganizer.createFolder(named: "News", in: context)
    let tech = try LibraryOrganizer.createFolder(named: "Tech", in: context)
    #expect(throws: LibraryOrganizer.EditError.folderNameTaken(existingName: "News")) {
      try LibraryOrganizer.renameFolder(id: tech.id, to: "NEWS", in: context)
    }
    #expect(try folders().map(\.name) == ["News", "Tech"])
  }

  @Test func deletingAFolderKeepsItsFeeds() throws {
    try addFeed("https://a.example/feed")
    let tech = try LibraryOrganizer.createFolder(named: "Tech", in: context)
    let news = try LibraryOrganizer.createFolder(named: "News", in: context)
    try LibraryOrganizer.setFolders([tech.id, news.id], forFeed: "https://a.example/feed", in: context)
    try LibraryOrganizer.deleteFolder(id: tech.id, in: context)
    #expect(try folders().map(\.name) == ["News"])
    let feed = try feed("https://a.example/feed")
    #expect(feed.folders.map(\.name) == ["News"])
    #expect(try context.fetchCount(FetchDescriptor<Feed>()) == 1)
  }

  @Test func aFeedCanBeInSeveralFoldersAndLeaveThem() throws {
    try addFeed("https://a.example/feed")
    try addFeed("https://b.example/feed")
    let tech = try LibraryOrganizer.createFolder(named: "Tech", in: context)
    let news = try LibraryOrganizer.createFolder(named: "News", in: context)
    try LibraryOrganizer.setFolders([news.id], forFeed: "https://b.example/feed", in: context)

    #expect(try LibraryOrganizer.setFolders([tech.id, news.id], forFeed: "https://a.example/feed", in: context))
    #expect(Set(try feed("https://a.example/feed").folders.map(\.name)) == ["Tech", "News"])
    #expect(try !LibraryOrganizer.setFolders([tech.id, news.id], forFeed: "https://a.example/feed", in: context))

    try LibraryOrganizer.setFolders([tech.id], forFeed: "https://a.example/feed", in: context)
    #expect(try feed("https://a.example/feed").folders.map(\.name) == ["Tech"])
    #expect(try feed("https://b.example/feed").folders.map(\.name) == ["News"], "other feeds untouched")
  }

  @Test func unknownFolderIDsThrowWithoutWriting() throws {
    try addFeed("https://a.example/feed")
    #expect(throws: LibraryOrganizer.EditError.folderNotFound(id: "missing")) {
      try LibraryOrganizer.setFolders(["missing"], forFeed: "https://a.example/feed", in: context)
    }
    #expect(throws: LibraryOrganizer.EditError.folderNotFound(id: "missing")) {
      try LibraryOrganizer.deleteFolder(id: "missing", in: context)
    }
  }
}
