import Foundation
import OPMLService
import SwiftData
import SyncStore

/// ``OPMLLibraryStore`` over SyncStore's SwiftData models, so OPMLService imports into and
/// exports from the app's real library.
///
/// - Feeds map 1:1 by `Feed.normalizedURL`; OPML title / custom title / site URL map onto
///   `Feed.title`, `Feed.customTitle`, `Feed.siteURL`. Imported feeds keep `Feed`'s defaults for
///   everything else (format `.rss`, healthy, no validators) until the first refresh.
/// - Folders are SyncStore's flat `Folder`s (name + sortOrder, many-to-many with feeds); OPMLService
///   applies the nested-outline → flat-folder rule before calling in. Names are matched
///   case- and whitespace-insensitively. New folders get `sortOrder` = existing max + 1.
/// - Memberships are written and read on `Folder.feeds` (the side declaring the relationship).
/// - Every successful write is saved immediately, so a partially completed import is persisted
///   and consistent with its summary (import is idempotent, so re-importing completes it). A
///   failed save rolls the context back and rethrows; OPMLService reports it per entry.
@MainActor
public final class SyncStoreOPMLLibrary: OPMLLibraryStore {
  public enum AdapterError: Error, Equatable, Sendable {
    case feedNotFound(normalizedURL: String)
    case folderNotFound(name: String)
  }

  private let context: ModelContext
  /// Successful `save()` calls; lets tests prove a re-import writes nothing.
  private(set) var saveCount = 0

  public init(context: ModelContext) {
    self.context = context
  }

  // MARK: - OPMLLibraryStore

  public func librarySnapshot() async throws -> OPMLLibrarySnapshot {
    let folders = try sortedFolders()
    let feeds = try context.fetch(FetchDescriptor<Feed>())

    var folderNamesByFeed: [String: [String]] = [:]
    for folder in folders {
      for feed in folder.feeds where !(folderNamesByFeed[feed.normalizedURL] ?? []).contains(folder.name) {
        folderNamesByFeed[feed.normalizedURL, default: []].append(folder.name)
      }
    }

    let entries = feeds
      .map { feed in
        OPMLFeed(
          normalizedURL: feed.normalizedURL,
          title: feed.title,
          customTitle: feed.customTitle,
          siteURL: feed.siteURL
        )
      }
      .sorted(by: Self.exportOrder)
      .map { OPMLLibrarySnapshot.Entry(feed: $0, folders: folderNamesByFeed[$0.normalizedURL] ?? []) }

    return OPMLLibrarySnapshot(feeds: entries, folders: folders.map(\.name))
  }

  public func insertFeedIfAbsent(_ feed: OPMLFeed) async throws -> OPMLInsertResult {
    if try existingFeed(normalizedURL: feed.normalizedURL) != nil {
      return .alreadyExists
    }
    context.insert(
      Feed(
        normalizedURL: feed.normalizedURL,
        title: feed.title,
        customTitle: feed.customTitle,
        siteURL: feed.siteURL
      )
    )
    try save()
    return .inserted
  }

  @discardableResult
  public func ensureFolder(named name: String) async throws -> Bool {
    let folders = try context.fetch(FetchDescriptor<Folder>())
    let key = OPMLFolderName.key(name)
    if folders.contains(where: { OPMLFolderName.key($0.name) == key }) {
      return false
    }
    let nextSortOrder = (folders.map(\.sortOrder).max() ?? -1) + 1
    context.insert(Folder(name: name, sortOrder: nextSortOrder))
    try save()
    return true
  }

  @discardableResult
  public func linkFeed(normalizedURL: String, toFolderNamed name: String) async throws -> Bool {
    guard let feed = try existingFeed(normalizedURL: normalizedURL) else {
      throw AdapterError.feedNotFound(normalizedURL: normalizedURL)
    }
    guard let folder = try existingFolder(named: name) else {
      throw AdapterError.folderNotFound(name: name)
    }
    if folder.feeds.contains(where: { $0.normalizedURL == normalizedURL }) {
      return false
    }
    folder.feeds.append(feed)
    try save()
    return true
  }

  // MARK: - Helpers

  private func existingFeed(normalizedURL: String) throws -> Feed? {
    let url = normalizedURL
    var descriptor = FetchDescriptor<Feed>(
      predicate: #Predicate { $0.normalizedURL == url }
    )
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  private func existingFolder(named name: String) throws -> Folder? {
    let key = OPMLFolderName.key(name)
    return try sortedFolders().first { OPMLFolderName.key($0.name) == key }
  }

  /// Folders in display order (sortOrder, then name for ties).
  private func sortedFolders() throws -> [Folder] {
    try context.fetch(FetchDescriptor<Folder>()).sorted {
      ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name)
    }
  }

  private func save() throws {
    do {
      try context.save()
      saveCount += 1
    } catch {
      context.rollback()
      throw error
    }
  }

  /// Export order: display name (Finder-style), then URL for determinism.
  private static func exportOrder(_ lhs: OPMLFeed, _ rhs: OPMLFeed) -> Bool {
    switch lhs.displayName.localizedStandardCompare(rhs.displayName) {
    case .orderedAscending: return true
    case .orderedDescending: return false
    case .orderedSame: return lhs.normalizedURL < rhs.normalizedURL
    }
  }
}
