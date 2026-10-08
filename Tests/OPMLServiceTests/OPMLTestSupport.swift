import Foundation
@testable import OPMLService

/// Order-insensitive view of a library, for "equivalent library" assertions.
struct LibraryView: Equatable, CustomStringConvertible {
  struct FeedView: Hashable {
    let url: String
    let title: String?
    let customTitle: String?
    let siteURL: String?
    let folders: Set<OPMLFolderPath>
  }

  let feeds: Set<FeedView>
  let folders: Set<OPMLFolderPath>

  init(_ snapshot: OPMLLibrarySnapshot) {
    feeds = Set(snapshot.feeds.map {
      FeedView(
        url: $0.feed.normalizedURL,
        title: $0.feed.title,
        customTitle: $0.feed.customTitle,
        siteURL: $0.feed.siteURL,
        folders: Set($0.folders)
      )
    })
    folders = Set(snapshot.folders)
  }

  var description: String {
    let feedLines = feeds.sorted { $0.url < $1.url }.map {
      "\($0.url) title=\($0.title ?? "nil") custom=\($0.customTitle ?? "nil") site=\($0.siteURL ?? "nil") folders=\($0.folders.map(\.description).sorted())"
    }
    return (feedLines + ["folders: \(folders.map(\.description).sorted())"]).joined(separator: "\n")
  }
}

extension OPMLLibrarySnapshot {
  func entry(_ url: String) -> Entry? {
    feeds.first { $0.feed.normalizedURL == url }
  }
}

func opml(_ body: String, version: String = "2.0") -> Data {
  Data("""
  <?xml version="1.0" encoding="UTF-8"?>
  <opml version="\(version)">
    <head><title>Test</title></head>
    <body>
  \(body)
    </body>
  </opml>
  """.utf8)
}

func makeService(_ store: InMemoryOPMLLibraryStore = InMemoryOPMLLibraryStore()) -> (OPMLService, InMemoryOPMLLibraryStore) {
  (OPMLService(store: store), store)
}

/// Store whose writes can be made to fail, to check failure accounting.
actor FailingInsertStore: OPMLLibraryStore {
  struct Boom: Error, CustomStringConvertible {
    var description: String { "boom" }
  }

  private let inner = InMemoryOPMLLibraryStore()
  private let failingURLs: Set<String>

  init(failingURLs: Set<String>) {
    self.failingURLs = failingURLs
  }

  func librarySnapshot() async throws -> OPMLLibrarySnapshot {
    await inner.librarySnapshot()
  }

  func insertFeedIfAbsent(_ feed: OPMLFeed) async throws -> OPMLInsertResult {
    if failingURLs.contains(feed.normalizedURL) { throw Boom() }
    return await inner.insertFeedIfAbsent(feed)
  }

  func ensureFolder(_ path: OPMLFolderPath) async throws -> Bool {
    await inner.ensureFolder(path)
  }

  func linkFeed(normalizedURL: String, toFolder path: OPMLFolderPath) async throws -> Bool {
    await inner.linkFeed(normalizedURL: normalizedURL, toFolder: path)
  }
}
