import FeedFetching
import FeedManagement
import Foundation
import OPMLService
import SwiftData
import SyncStore
import SyncStoreFeedFetching
import SyncStoreOPML

/// Production ``FeedLibraryManaging`` (AUR-51): FeedFetching for Add Feed, SyncStore for the writes
/// (``FeedSubscriptions``, ``LibraryOrganizer``), `SyncStoreOPMLLibrary` for OPML.
///
/// - Add Feed: one `subscribe`. A page with several feeds returns them as choices (titles fall back
///   to the address host); nothing is written until one is picked. A feed already in the library
///   (by normalized URL, before or after the fetch) is `.alreadyFollowing` with its library name.
///   Fetched items are dropped: `refreshNewFeeds` stores them through the refresh coordinator.
/// - `didChangeLibrary` fires after every write that changed something (the app hands sync a
///   fire-and-forget task); `refreshNewFeeds` fires after a write that added feeds. Neither is
///   awaited, so a sheet never waits on the network after the write is saved.
@MainActor
public final class LibraryManager: FeedLibraryManaging {
  private let context: ModelContext
  private let client: FeedFetchingClient
  private let didChangeLibrary: @MainActor () -> Void
  private let refreshNewFeeds: @MainActor () -> Void

  public init(
    context: ModelContext,
    client: FeedFetchingClient,
    refreshNewFeeds: @escaping @MainActor () -> Void,
    didChangeLibrary: @escaping @MainActor () -> Void = {}
  ) {
    self.context = context
    self.client = client
    self.refreshNewFeeds = refreshNewFeeds
    self.didChangeLibrary = didChangeLibrary
  }

  // MARK: - Add Feed

  public func addFeed(at url: URL) async throws -> AddFeedResult {
    let existing: Set<String>
    do {
      existing = try FeedSubscriptions.subscribedFeedIDs(in: context)
    } catch {
      throw AddFeedFailure.unreadable
    }
    let outcome: SubscribeOutcome
    do {
      outcome = try await client.subscribe(to: url, existingNormalizedFeedIDs: existing)
    } catch let error as SubscribeError {
      if case .duplicate(let id) = error { return .alreadyFollowing(title: libraryName(of: id)) }
      throw Self.failure(for: error)
    } catch {
      throw AddFeedFailure.unreachable
    }
    switch outcome {
    case .choose(let candidates):
      return .choose(candidates.map { candidate in
        FeedChoice(
          url: candidate.url,
          title: Self.nonEmpty(candidate.title) ?? candidate.url.host() ?? candidate.url.absoluteString,
          isFollowed: existing.contains(FeedFetchingClient.normalizedFeedURL(candidate.url)))
      })
    case .resolved(let feed):
      let inserted: Bool
      do {
        inserted = try FeedSubscriptions.insertFeedIfAbsent(SubscribedFeed(feed), in: context)
      } catch {
        throw AddFeedFailure.unreadable
      }
      guard inserted else { return .alreadyFollowing(title: libraryName(of: feed.id)) }
      didChangeLibrary()
      refreshNewFeeds()
      return .added(title: Self.nonEmpty(feed.title) ?? url.host() ?? feed.id)
    }
  }

  static func failure(for error: SubscribeError) -> AddFeedFailure {
    switch error {
    case .notAFeed, .duplicate: .notAFeed
    case .invalidURL: .invalidAddress
    case .fetchFailed: .unreachable
    case .parseFailed: .unreadable
    }
  }

  private func libraryName(of normalizedURL: String) -> String {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == normalizedURL })
    descriptor.fetchLimit = 1
    let feed = try? context.fetch(descriptor).first
    return Self.nonEmpty(feed?.customTitle) ?? Self.nonEmpty(feed?.title) ?? normalizedURL
  }

  private static func nonEmpty(_ text: String?) -> String? {
    guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
  }

  // MARK: - Feeds and folders

  public func renameFeed(id: String, to name: String) throws {
    if try LibraryOrganizer.renameFeed(normalizedURL: id, to: name, in: context) { didChangeLibrary() }
  }

  public func createFolder(named name: String) throws -> ManagedFolder {
    let folder = try organizing { try LibraryOrganizer.createFolder(named: name, in: context) }
    didChangeLibrary()
    return ManagedFolder(id: folder.id, name: folder.name, sortOrder: folder.sortOrder)
  }

  public func renameFolder(id: String, to name: String) throws {
    try organizing { try LibraryOrganizer.renameFolder(id: id, to: name, in: context) }
    didChangeLibrary()
  }

  public func deleteFolder(id: String) throws {
    try LibraryOrganizer.deleteFolder(id: id, in: context)
    didChangeLibrary()
  }

  public func setFolders(_ folderIDs: Set<String>, forFeed id: String) throws {
    if try LibraryOrganizer.setFolders(folderIDs, forFeed: id, in: context) { didChangeLibrary() }
  }

  private func organizing<T>(_ write: () throws -> T) throws -> T {
    do {
      return try write()
    } catch LibraryOrganizer.EditError.emptyFolderName {
      throw FolderEditFailure.emptyName
    } catch LibraryOrganizer.EditError.folderNameTaken(let existingName) {
      throw FolderEditFailure.nameTaken(existingName: existingName)
    }
  }

  // MARK: - OPML

  /// Imports at any time (stories 30–32). A file with no usable feeds is a summary, not an error:
  /// the summary says why each entry was skipped or failed.
  public func importOPML(_ data: Data) async throws -> OPMLImportSummary {
    let summary = try await OPMLService(store: SyncStoreOPMLLibrary(context: context)).importOPML(data)
    if summary.added > 0 || summary.foldersCreated > 0 || summary.membershipsCreated > 0 {
      didChangeLibrary()
    }
    if summary.added > 0 { refreshNewFeeds() }
    return summary
  }

  public func exportOPML() async throws -> Data {
    try await OPMLService(store: SyncStoreOPMLLibrary(context: context)).exportOPML()
  }
}
