import FeedFetching
import Foundation
import OPMLService
import SwiftData
import SyncStore
import Testing
@testable import OnboardingLibrary

/// URL-keyed fake transport; unknown URLs fail like an unreachable host.
private final class StubTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var bodies: [String: (data: Data, contentType: String)] = [:]
  private var requested: [URL] = []

  var requestedURLs: [URL] { lock.withLock { requested } }

  func serve(_ url: String, _ body: String, contentType: String) {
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

@MainActor
private final class Fixture {
  let container: ModelContainer
  let context: ModelContext
  let transport = StubTransport()
  private(set) var changes = 0
  private(set) lazy var library = FirstRunLibrary(
    context: context,
    client: FeedFetchingClient(transport: transport),
    didChangeLibrary: { [unowned self] in changes += 1 }  // synchronous notification (B1)
  )

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
  }

  func feeds() throws -> [Feed] {
    try context.fetch(FetchDescriptor<Feed>()).sorted { $0.normalizedURL < $1.normalizedURL }
  }
}

// MARK: - AUR-70: production subscribe / OPML import for first run

@MainActor
struct FirstRunLibrarySubscribeTests {
  @Test func directFeedIsAddedToTheLibrary() async throws {
    let fixture = try Fixture()
    fixture.transport.serve("https://example.com/feed.xml", rss("Example"), contentType: "application/rss+xml")
    try await fixture.library.subscribe(URL(string: "https://example.com/feed.xml")!)
    let feeds = try fixture.feeds()
    #expect(feeds.map(\.normalizedURL) == ["https://example.com/feed.xml"])
    #expect(feeds.first?.title == "Example")
    #expect(feeds.first?.format == .rss)
    #expect(fixture.changes == 1)
  }

  @Test func alreadySubscribedFeedIsSuccessWithoutARequestOrDuplicate() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://example.com/feed.xml"))
    try fixture.context.save()
    try await fixture.library.subscribe(URL(string: "https://Example.com/feed.xml/")!)
    #expect(try fixture.feeds().count == 1)
    #expect(fixture.transport.requestedURLs.isEmpty)
    #expect(fixture.changes == 0)
  }

  @Test func pageWithSeveralFeedsSubscribesTheFirstAdvertisedOne() async throws {
    let fixture = try Fixture()
    fixture.transport.serve(
      "https://example.com",
      """
      <html><head>
        <link rel="alternate" type="application/rss+xml" title="Posts" href="/posts.xml">
        <link rel="alternate" type="application/rss+xml" title="Comments" href="/comments.xml">
      </head></html>
      """,
      contentType: "text/html")
    fixture.transport.serve("https://example.com/posts.xml", rss("Posts"), contentType: "application/rss+xml")
    fixture.transport.serve("https://example.com/comments.xml", rss("Comments"), contentType: "application/rss+xml")
    try await fixture.library.subscribe(URL(string: "https://example.com")!)
    #expect(try fixture.feeds().map(\.normalizedURL) == ["https://example.com/posts.xml"])
  }

  /// The change hook is a notification, not an awaited sync round: it's a plain synchronous
  /// closure, so a slow iCloud round can never hold up first run.
  @Test func changeHookIsASynchronousNotification() async throws {
    let fixture = try Fixture()
    fixture.transport.serve("https://example.com/feed.xml", rss("Example"), contentType: "application/rss+xml")
    let hook: @MainActor () -> Void = {}
    let library = FirstRunLibrary(
      context: fixture.context, client: FeedFetchingClient(transport: fixture.transport), didChangeLibrary: hook)
    try await library.subscribe(URL(string: "https://example.com/feed.xml")!)
    #expect(try fixture.feeds().count == 1)
  }

  @Test func eachFetchSkipsFeedsAlreadyInTheLibrary() async throws {
    // A page whose first advertised feed is already subscribed: that counts as success.
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://example.com/posts.xml"))
    try fixture.context.save()
    fixture.transport.serve(
      "https://example.com",
      """
      <html><head>
        <link rel="alternate" type="application/rss+xml" href="/posts.xml">
        <link rel="alternate" type="application/rss+xml" href="/comments.xml">
      </head></html>
      """,
      contentType: "text/html")
    try await fixture.library.subscribe(URL(string: "https://example.com")!)
    #expect(try fixture.feeds().count == 1)
    #expect(fixture.changes == 0)
  }

  @Test func failedFetchThrowsAndWritesNothing() async throws {
    let fixture = try Fixture()
    await #expect(throws: (any Error).self) {
      try await fixture.library.subscribe(URL(string: "https://unreachable.example/feed")!)
    }
    #expect(try fixture.feeds().isEmpty)
    #expect(fixture.changes == 0)
  }

  @Test func nonWebSchemeIsRejectedBeforeAnyRequest() async throws {
    let fixture = try Fixture()
    for raw in ["ftp://example.com/feed.xml", "file:///etc/passwd", "gopher://example.com/feed"] {
      await #expect(throws: SubscribeError.invalidURL) {
        try await fixture.library.subscribe(URL(string: raw)!)
      }
    }
    #expect(fixture.transport.requestedURLs.isEmpty)
    #expect(try fixture.feeds().isEmpty)
  }
}

@MainActor
struct FirstRunLibraryOPMLTests {
  private func opml(_ outlines: String) -> Data {
    Data("<?xml version=\"1.0\"?><opml version=\"2.0\"><head/><body>\(outlines)</body></opml>".utf8)
  }

  @Test func importAddsFeedsAndReportsTheChange() async throws {
    let fixture = try Fixture()
    let summary = try await fixture.library.importOPML(opml("""
      <outline text="A" xmlUrl="https://a.example/feed"/>
      <outline text="B" xmlUrl="https://b.example/feed"/>
      """))
    #expect(summary.added == 2)
    #expect(try fixture.feeds().map(\.normalizedURL) == ["https://a.example/feed", "https://b.example/feed"])
    #expect(fixture.changes == 1)
    #expect(fixture.transport.requestedURLs.isEmpty)
  }

  @Test func fileOfFeedsAlreadySubscribedIsASuccess() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Feed(normalizedURL: "https://a.example/feed"))
    try fixture.context.save()
    let summary = try await fixture.library.importOPML(opml(#"<outline text="A" xmlUrl="https://a.example/feed"/>"#))
    #expect(summary.added == 0)
  }

  @Test func fileWithNoUsableFeedThrows() async throws {
    let fixture = try Fixture()
    await #expect(throws: FirstRunLibrary.ImportError.noFeeds) {
      try await fixture.library.importOPML(opml(#"<outline text="Bad" xmlUrl="javascript:alert(1)"/>"#))
    }
    #expect(try fixture.feeds().isEmpty)
  }

  @Test func notOPMLThrows() async throws {
    let fixture = try Fixture()
    await #expect(throws: (any Error).self) {
      try await fixture.library.importOPML(Data("not opml at all".utf8))
    }
  }
}
