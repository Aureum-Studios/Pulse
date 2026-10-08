import Foundation

/// Dictionary-backed ``OPMLLibraryStore`` for tests, previews, and fixtures.
/// Folder names match case- and whitespace-insensitively, like `SyncStoreOPMLLibrary`.
public actor InMemoryOPMLLibraryStore: OPMLLibraryStore {
  private var feedOrder: [String] = []
  private var feedsByURL: [String: OPMLFeed] = [:]
  private var folderOrder: [String] = []
  private var memberships: [String: [String]] = [:]

  public init() {}

  /// Seeds the store from a snapshot (folders referenced only by feeds are added too).
  public init(snapshot: OPMLLibrarySnapshot) {
    for name in snapshot.folders {
      _ = Self.addFolder(name, to: &folderOrder)
    }
    for entry in snapshot.feeds where feedsByURL[entry.feed.normalizedURL] == nil {
      feedOrder.append(entry.feed.normalizedURL)
      feedsByURL[entry.feed.normalizedURL] = entry.feed
      for name in entry.folders {
        let stored = Self.addFolder(name, to: &folderOrder)
        if !(memberships[entry.feed.normalizedURL] ?? []).contains(stored) {
          memberships[entry.feed.normalizedURL, default: []].append(stored)
        }
      }
    }
  }

  public func librarySnapshot() -> OPMLLibrarySnapshot {
    OPMLLibrarySnapshot(
      feeds: feedOrder.compactMap { url in
        feedsByURL[url].map { OPMLLibrarySnapshot.Entry(feed: $0, folders: memberships[url] ?? []) }
      },
      folders: folderOrder
    )
  }

  public func insertFeedIfAbsent(_ feed: OPMLFeed) -> OPMLInsertResult {
    guard feedsByURL[feed.normalizedURL] == nil else { return .alreadyExists }
    feedOrder.append(feed.normalizedURL)
    feedsByURL[feed.normalizedURL] = feed
    return .inserted
  }

  @discardableResult
  public func ensureFolder(named name: String) -> Bool {
    guard Self.existingFolder(matching: name, in: folderOrder) == nil else { return false }
    folderOrder.append(name)
    return true
  }

  @discardableResult
  public func linkFeed(normalizedURL: String, toFolderNamed name: String) -> Bool {
    guard feedsByURL[normalizedURL] != nil, let stored = Self.existingFolder(matching: name, in: folderOrder) else {
      return false
    }
    guard !(memberships[normalizedURL] ?? []).contains(stored) else { return false }
    memberships[normalizedURL, default: []].append(stored)
    return true
  }

  private static func existingFolder(matching name: String, in folders: [String]) -> String? {
    let key = OPMLFolderName.key(name)
    return folders.first { OPMLFolderName.key($0) == key }
  }

  /// Returns the stored spelling, adding the folder if needed.
  private static func addFolder(_ name: String, to folders: inout [String]) -> String {
    if let existing = existingFolder(matching: name, in: folders) { return existing }
    folders.append(name)
    return name
  }
}

/// Folder-name matching rule shared by the importer and stores.
public enum OPMLFolderName {
  /// Case- and whitespace-insensitive comparison key: trims, collapses internal whitespace runs,
  /// lowercases. `"  Tech   News "` and `"tech news"` are the same folder.
  public static func key(_ name: String) -> String {
    name.collapsingWhitespace.lowercased()
  }
}
