import FeedManagement
import Foundation
import OPMLService

/// Records every call; answers from scripted results.
@MainActor
final class FakeFeedLibrary: FeedLibraryManaging {
  enum Call: Equatable {
    case addFeed(URL)
    case renameFeed(id: String, name: String)
    case createFolder(String)
    case renameFolder(id: String, name: String)
    case deleteFolder(String)
    case setFolders(Set<String>, feed: String)
    case importOPML(Data)
    case exportOPML
  }

  private(set) var calls: [Call] = []
  var addResults: [URL: Result<AddFeedResult, AddFeedFailure>] = [:]
  var folderError: (any Error)?
  var writeError: (any Error)?
  var importResult: Result<OPMLImportSummary, OPMLError> = .success(OPMLImportSummary())
  var exportData = Data("<opml/>".utf8)

  func addFeed(at url: URL) async throws -> AddFeedResult {
    calls.append(.addFeed(url))
    guard let result = addResults[url] else { throw AddFeedFailure.unreachable }
    return try result.get()
  }

  func renameFeed(id: String, to name: String) throws {
    calls.append(.renameFeed(id: id, name: name))
    if let writeError { throw writeError }
  }

  func createFolder(named name: String) throws -> ManagedFolder {
    calls.append(.createFolder(name))
    if let folderError { throw folderError }
    return ManagedFolder(id: "new", name: name, sortOrder: 0)
  }

  func renameFolder(id: String, to name: String) throws {
    calls.append(.renameFolder(id: id, name: name))
    if let folderError { throw folderError }
  }

  func deleteFolder(id: String) throws {
    calls.append(.deleteFolder(id))
    if let writeError { throw writeError }
  }

  func setFolders(_ folderIDs: Set<String>, forFeed id: String) throws {
    calls.append(.setFolders(folderIDs, feed: id))
    if let writeError { throw writeError }
  }

  func importOPML(_ data: Data) async throws -> OPMLImportSummary {
    calls.append(.importOPML(data))
    return try importResult.get()
  }

  func exportOPML() async throws -> Data {
    calls.append(.exportOPML)
    return exportData
  }
}
