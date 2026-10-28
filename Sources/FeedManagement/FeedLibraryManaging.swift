import Foundation
import OPMLService

/// A subscription as Feed management shows it, mapped by the app from `SyncStore.Feed` so this
/// module stays free of SwiftData.
public struct ManagedFeed: Hashable, Identifiable, Sendable {
  /// Normalized feed URL (the feed's identity).
  public let id: String
  /// The feed's own title, if it has one.
  public let title: String?
  /// The user's local name for it, if any.
  public let customTitle: String?
  public let folderIDs: Set<String>

  public init(id: String, title: String?, customTitle: String?, folderIDs: Set<String>) {
    self.id = id
    self.title = title
    self.customTitle = customTitle
    self.folderIDs = folderIDs
  }

  /// Custom name, then the feed's title, then its address (the OPML `displayName` rule).
  public var displayName: String { customTitle ?? title ?? id }
}

/// A folder as Feed management shows it (`SyncStore.Folder`).
public struct ManagedFolder: Hashable, Identifiable, Sendable {
  public let id: String
  public let name: String
  public let sortOrder: Int

  public init(id: String, name: String, sortOrder: Int) {
    self.id = id
    self.name = name
    self.sortOrder = sortOrder
  }
}

/// The library as Feed management lists it: folders in display order, feeds by name.
public struct ManagedLibrary: Equatable, Sendable {
  public let feeds: [ManagedFeed]
  public let folders: [ManagedFolder]

  public init(feeds: [ManagedFeed], folders: [ManagedFolder]) {
    self.feeds = feeds.sorted {
      switch $0.displayName.localizedStandardCompare($1.displayName) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame: $0.id < $1.id
      }
    }
    self.folders = folders.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
  }

  public static let empty = ManagedLibrary(feeds: [], folders: [])

  public func feeds(in folderID: String) -> [ManagedFeed] {
    feeds.filter { $0.folderIDs.contains(folderID) }
  }
}

/// One feed a web page advertises (HTML discovery found several).
public struct FeedChoice: Hashable, Identifiable, Sendable {
  public let url: URL
  public let title: String
  /// Already in the library: choosing it shows the duplicate warning.
  public let isFollowed: Bool

  public var id: URL { url }

  public init(url: URL, title: String, isFollowed: Bool) {
    self.url = url
    self.title = title
    self.isFollowed = isFollowed
  }
}

/// What adding an address did.
public enum AddFeedResult: Equatable, Sendable {
  /// Subscribed; `title` is the new feed's name.
  case added(title: String)
  /// The address is a page advertising several feeds; nothing was added.
  case choose([FeedChoice])
  /// Already in the library (`title` is its name there); nothing was added.
  case alreadyFollowing(title: String)
}

/// Why an address couldn't be added (story 15). The app maps FeedFetching's errors onto these.
public enum AddFeedFailure: Error, Equatable, Sendable {
  /// Neither a feed nor a page that links to one.
  case notAFeed
  /// The address couldn't be used.
  case invalidAddress
  /// The request failed (offline, unknown host, server error).
  case unreachable
  /// Fetched, but the feed couldn't be read.
  case unreadable
}

/// Folder edits the library refuses.
public enum FolderEditFailure: Error, Equatable, Sendable {
  case emptyName
  case nameTaken(existingName: String)
}

/// Library writes behind Feed management (AUR-51). The app conforms this over FeedFetching +
/// SyncStore (`FeedManagementLibrary`); tests use a fake. Every write is saved before it returns,
/// and the views read the result back from the store, so nothing asks to relaunch.
@MainActor
public protocol FeedLibraryManaging: AnyObject, Sendable {
  /// Subscribes to a validated address (a feed, or a page that links to one or more).
  /// - Throws: ``AddFeedFailure``.
  func addFeed(at url: URL) async throws -> AddFeedResult
  /// Sets the feed's local name; empty clears it.
  func renameFeed(id: String, to name: String) throws
  /// - Throws: ``FolderEditFailure``.
  func createFolder(named name: String) throws -> ManagedFolder
  /// - Throws: ``FolderEditFailure``.
  func renameFolder(id: String, to name: String) throws
  /// Removes the folder only; its feeds stay subscribed.
  func deleteFolder(id: String) throws
  /// Makes the feed a member of exactly these folders.
  func setFolders(_ folderIDs: Set<String>, forFeed id: String) throws
  /// - Throws: `OPMLError` when the file isn't OPML.
  func importOPML(_ data: Data) async throws -> OPMLImportSummary
  /// Every subscription and folder as OPML.
  func exportOPML() async throws -> Data
}
