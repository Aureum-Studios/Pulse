import FeedManagement
import SyncStore

extension ManagedFeed {
  /// Feed management's copy of a library feed.
  public init(_ feed: Feed) {
    self.init(
      id: feed.normalizedURL, title: feed.title, customTitle: feed.customTitle,
      folderIDs: Set(feed.folders.map(\.id)))
  }
}

extension ManagedFolder {
  public init(_ folder: Folder) {
    self.init(id: folder.id, name: folder.name, sortOrder: folder.sortOrder)
  }
}

extension ManagedLibrary {
  /// The library as `@Query` returns it (any order).
  public init(feeds: [Feed], folders: [Folder]) {
    self.init(feeds: feeds.map(ManagedFeed.init), folders: folders.map(ManagedFolder.init))
  }
}
