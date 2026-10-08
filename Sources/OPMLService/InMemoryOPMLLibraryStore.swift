import Foundation

/// Dictionary-backed ``OPMLLibraryStore`` for tests, previews, and fixtures.
public actor InMemoryOPMLLibraryStore: OPMLLibraryStore {
  private var feedOrder: [String] = []
  private var feedsByURL: [String: OPMLFeed] = [:]
  private var folderOrder: [OPMLFolderPath] = []
  private var memberships: [String: [OPMLFolderPath]] = [:]

  public init() {}

  /// Seeds the store from a snapshot (parents of nested folders are added implicitly).
  public init(snapshot: OPMLLibrarySnapshot) {
    for path in snapshot.folders {
      for prefix in path.prefixes where !folderOrder.contains(prefix) {
        folderOrder.append(prefix)
      }
    }
    for entry in snapshot.feeds where feedsByURL[entry.feed.normalizedURL] == nil {
      feedOrder.append(entry.feed.normalizedURL)
      feedsByURL[entry.feed.normalizedURL] = entry.feed
      for path in entry.folders where !path.isRoot {
        for prefix in path.prefixes where !folderOrder.contains(prefix) {
          folderOrder.append(prefix)
        }
        if !(memberships[entry.feed.normalizedURL] ?? []).contains(path) {
          memberships[entry.feed.normalizedURL, default: []].append(path)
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
  public func ensureFolder(_ path: OPMLFolderPath) -> Bool {
    guard !path.isRoot, !folderOrder.contains(path) else { return false }
    folderOrder.append(path)
    return true
  }

  @discardableResult
  public func linkFeed(normalizedURL: String, toFolder path: OPMLFolderPath) -> Bool {
    guard !path.isRoot, feedsByURL[normalizedURL] != nil else { return false }
    if !folderOrder.contains(path) { folderOrder.append(path) }
    guard !(memberships[normalizedURL] ?? []).contains(path) else { return false }
    memberships[normalizedURL, default: []].append(path)
    return true
  }

  // MARK: - Test conveniences (not part of the seam)

  /// Simulates a local rename in the app.
  public func setCustomTitle(_ title: String?, forFeed normalizedURL: String) {
    feedsByURL[normalizedURL]?.customTitle = title
  }
}
