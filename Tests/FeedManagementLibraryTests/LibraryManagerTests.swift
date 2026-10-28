import FeedFetching
import FeedManagement
import Foundation
import OPMLService
import SwiftData
import SyncStore
import Testing
@testable import FeedManagementLibrary

/// URL-keyed fake transport; unknown URLs fail like an unreachable host.
private final class StubTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var bodies: [String: (data: Data, contentType: String)] = [:]
  private var requested: [URL] = []

  var requestedURLs: [URL] { lock.withLock { requested } }

  func serve(_ url: String, _ body: String, contentType: String = "application/rss+xml") {
    lock.withLock { bodies[url] = (Data(body.utf8), contentType) }
  }

  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    let url = try #require(request.url)
    let body = lock.withLock { () -> (data: Data, contentType: String)? in
      requested.append(url)
      return bodies[url.absoluteString]
    }
    guard let body else { throw URLError(.cannotFindHost) }
    let response = try #require(
      HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": body.contentType]))
    return HTTPTransportResponse(data: body.data, response: response)
  }
}

private func rss(_ title: String) -> String {
  """
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0"><channel>
    <title>\(title)</title>
    <link>https://example.com/</link>
    <item><title>Hello</title><link>https://example.com/hello</link><guid>g1</guid></item>
  </channel></rss>
  """
}

private let twoFeedPage = """
  <html><head>
    <link rel="alternate" type="application/rss+xml" title="Posts" href="/posts.xml">
    <link rel="alternate" type="application/atom+xml" href="/atom.xml">
  </head></html>
  """

@MainActor
private final class Fixture {
  let container: ModelContainer
  let context: ModelContext
  let transport = StubTransport()
  private(set) var changes = 0
  private(set) var refreshes = 0
  private(set) lazy var manager = LibraryManager(
    context: context,
    client: FeedFetchingClient(transport: transport),
    refreshNewFeeds: { [unowned self] in refreshes += 1 },
    didChangeLibrary: { [unowned self] in changes += 1 })

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
  }

  func feeds() throws -> [Feed] {
    try context.fetch(FetchDescriptor<Feed>()).sorted { $0.normalizedURL < $1.normalizedURL }
  }

  func folders() throws -> [Folder] {
    try context.fetch(FetchDescriptor<Folder>()).sorted { $0.sortOrder < $1.sortOrder }
  }

  /// A store that reads another context, like the views' `@Query` would.
  func freshFeeds() throws -> [Feed] {
    try ModelContext(container).fetch(FetchDescriptor<Feed>())
  }
}

// MARK: - Add Feed (stories 12–16)

@MainActor
struct LibraryManagerAddFeedTests {
  @Test func aFeedAddressIsSubscribedSavedAndRefreshed() async throws {
    let fixture = try Fixture()
    fixture.transport.serve("https://example.com/feed.xml", rss("Example"))
    let result = try await fixture.manager.addFeed(at: URL(string: "https://example.com/feed.xml")!)
    #expect(result == .added(title: "Example"))
    #expect(try fixture.freshFeeds().map(\.normalizedURL) == ["https://example.com/feed.xml"])
    #expect(fixture.changes == 1)
    #expect(fixture.refreshes == 1)
  }

  @Test func aPageWithSeveralFeedsOffersThemAllAndWritesNothing() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://example.com/posts.xml", title: "Posts"))
    try fixture.context.save()
    fixture.transport.serve("https://example.com", twoFeedPage, contentType: "text/html")
    let result = try await fixture.manager.addFeed(at: URL(string: "https://example.com")!)
    #expect(
      result == .choose([
        FeedChoice(url: URL(string: "https://example.com/posts.xml")!, title: "Posts", isFollowed: true),
        FeedChoice(url: URL(string: "https://example.com/atom.xml")!, title: "example.com", isFollowed: false),
      ]))
    #expect(try fixture.feeds().count == 1)
    #expect(fixture.changes == 0)
  }

  @Test func aFeedAlreadyFollowedIsAWarningWithItsLibraryName() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://example.com/feed.xml", title: "Example", customTitle: "Mine"))
    try fixture.context.save()
    let result = try await fixture.manager.addFeed(at: URL(string: "https://EXAMPLE.com/feed.xml")!)
    #expect(result == .alreadyFollowing(title: "Mine"))
    #expect(fixture.transport.requestedURLs.isEmpty)
    #expect(try fixture.feeds().count == 1)
    #expect(fixture.changes == 0)
    #expect(fixture.refreshes == 0)
  }

  @Test func anUnreachableAddressSaysSo() async throws {
    let fixture = try Fixture()
    await #expect(throws: AddFeedFailure.unreachable) {
      try await fixture.manager.addFeed(at: URL(string: "https://nowhere.example/feed")!)
    }
    #expect(try fixture.feeds().isEmpty)
  }

  @Test func aPageWithoutFeedsIsNotAFeed() async throws {
    let fixture = try Fixture()
    fixture.transport.serve("https://example.com/about", "<html><body>Hi</body></html>", contentType: "text/html")
    await #expect(throws: AddFeedFailure.notAFeed) {
      try await fixture.manager.addFeed(at: URL(string: "https://example.com/about")!)
    }
  }

  @Test func errorsMapOntoWhatTheUserCanDo() {
    #expect(LibraryManager.failure(for: .invalidURL) == .invalidAddress)
    #expect(LibraryManager.failure(for: .fetchFailed("x")) == .unreachable)
    #expect(LibraryManager.failure(for: .parseFailed(nil)) == .unreadable)
    #expect(LibraryManager.failure(for: .notAFeed) == .notAFeed)
  }
}

// MARK: - Rename, folders (stories 17, 23–26)

@MainActor
struct LibraryManagerOrganizeTests {
  @Test func foldersAreCreatedRenamedAndDeletedWithoutLosingFeeds() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://a.example/feed", title: "A"))
    try fixture.context.save()
    let manager = fixture.manager
    let tech = try manager.createFolder(named: " Tech ")
    #expect(tech.name == "Tech")
    try manager.setFolders([tech.id], forFeed: "https://a.example/feed")
    try manager.renameFolder(id: tech.id, to: "Technology")
    #expect(try fixture.folders().map(\.name) == ["Technology"])
    #expect(try fixture.folders().first?.feeds.map(\.normalizedURL) == ["https://a.example/feed"])

    try manager.deleteFolder(id: tech.id)
    #expect(try fixture.folders().isEmpty)
    #expect(try fixture.feeds().map(\.normalizedURL) == ["https://a.example/feed"])
    #expect(fixture.changes == 4)
  }

  @Test func folderNameRulesComeBackAsFolderFailures() throws {
    let fixture = try Fixture()
    _ = try fixture.manager.createFolder(named: "Tech")
    #expect(throws: FolderEditFailure.nameTaken(existingName: "Tech")) {
      try fixture.manager.createFolder(named: "tech")
    }
    #expect(throws: FolderEditFailure.emptyName) {
      try fixture.manager.createFolder(named: "  ")
    }
  }

  @Test func renamingAFeedChangesOnlyItsLocalName() throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://a.example/feed", title: "A"))
    try fixture.context.save()
    try fixture.manager.renameFeed(id: "https://a.example/feed", to: "Mine")
    #expect(try fixture.freshFeeds().first?.customTitle == "Mine")
    #expect(try fixture.freshFeeds().first?.title == "A")
    try fixture.manager.renameFeed(id: "https://a.example/feed", to: "")
    #expect(try fixture.freshFeeds().first?.customTitle == nil)
    #expect(fixture.changes == 2)
  }
}

// MARK: - OPML (stories 30–34)

@MainActor
struct LibraryManagerOPMLTests {
  let opml = Data(
    """
    <?xml version="1.0"?>
    <opml version="2.0"><head><title>Subs</title></head><body>
      <outline text="Tech">
        <outline type="rss" text="A" xmlUrl="https://a.example/feed"/>
      </outline>
      <outline type="rss" text="B" xmlUrl="https://b.example/feed"/>
      <outline type="rss" text="Broken" xmlUrl="ftp://c.example/feed"/>
    </body></opml>
    """.utf8)

  @Test func importAddsFeedsAndFoldersThenRefreshesOnce() async throws {
    let fixture = try Fixture()
    let summary = try await fixture.manager.importOPML(opml)
    #expect(summary.added == 2)
    #expect(summary.failed == 1)
    #expect(summary.foldersCreated == 1)
    #expect(try fixture.folders().map(\.name) == ["Tech"])
    #expect(fixture.changes == 1)
    #expect(fixture.refreshes == 1)
  }

  @Test func importingAgainAddsNothingAndDoesntRefresh() async throws {
    let fixture = try Fixture()
    _ = try await fixture.manager.importOPML(opml)
    let again = try await fixture.manager.importOPML(opml)
    #expect(again.added == 0)
    #expect(again.skipped == 2)
    #expect(try fixture.feeds().count == 2)
    #expect(fixture.refreshes == 1)
  }

  @Test func aFileThatIsNotOPMLThrows() async throws {
    let fixture = try Fixture()
    await #expect(throws: OPMLError.self) {
      try await fixture.manager.importOPML(Data("<html></html>".utf8))
    }
  }

  @Test func exportRoundTripsTheLibrary() async throws {
    let fixture = try Fixture()
    _ = try await fixture.manager.importOPML(opml)
    let exported = try await fixture.manager.exportOPML()

    let other = try Fixture()
    let summary = try await other.manager.importOPML(exported)
    #expect(summary.added == 2)
    #expect(try other.folders().map(\.name) == ["Tech"])
    #expect(try other.folders().first?.feeds.map(\.normalizedURL) == ["https://a.example/feed"])
  }
}

// MARK: - What the screens list

@MainActor
struct ManagedLibraryFromStoreTests {
  @Test func feedsCarryTheirNamesAndFolders() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://a.example/feed", title: "A", customTitle: "Mine"))
    fixture.context.insert(Feed(normalizedURL: "https://b.example/feed"))
    try fixture.context.save()
    let tech = try fixture.manager.createFolder(named: "Tech")
    try fixture.manager.setFolders([tech.id], forFeed: "https://a.example/feed")

    let library = ManagedLibrary(
      feeds: try fixture.context.fetch(FetchDescriptor<Feed>()), folders: try fixture.context.fetch(FetchDescriptor<Folder>()))
    #expect(library.folders == [tech])
    #expect(library.feeds.map(\.displayName) == ["https://b.example/feed", "Mine"])
    #expect(library.feeds(in: tech.id).map(\.id) == ["https://a.example/feed"])
  }
}
