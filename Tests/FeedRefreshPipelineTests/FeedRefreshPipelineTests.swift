import FeedFetching
import FeedHealth
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-37 T1: the production FeedRefreshing path end to end,
// FeedFetchingClient over a fake transport → SyncStore's FeedLibraryWriter (in-memory store).

private let feedID = "https://a.example/feed"
private let feedURL = URL(string: feedID)!
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func rss(_ items: [(guid: String, title: String)], channelTitle: String = "Channel A") -> Data {
  let body = items.map {
    "<item><guid>\($0.guid)</guid><title>\($0.title)</title><link>https://a.example/\($0.guid)</link>"
      + "<description>Summary \($0.guid)</description></item>"
  }.joined()
  return Data("""
    <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>\(channelTitle)</title>\
    <link>https://a.example/</link>\(body)</channel></rss>
    """.utf8)
}

private func http(_ status: Int, _ body: Data = Data(), headers: [String: String] = [:]) -> HTTPTransportResponse {
  var h = headers
  if status == 200 { h["Content-Type"] = "application/rss+xml" }
  return HTTPTransportResponse(
    data: body,
    response: HTTPURLResponse(url: feedURL, statusCode: status, httpVersion: "HTTP/1.1", headerFields: h)!)
}

/// Answers each request with the next queued handler and records the requests.
private final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var script: [@Sendable (URLRequest) throws -> HTTPTransportResponse]
  private(set) var requests: [URLRequest] = []
  init(_ script: [@Sendable (URLRequest) throws -> HTTPTransportResponse]) { self.script = script }
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    let next = lock.withLock { () -> (@Sendable (URLRequest) throws -> HTTPTransportResponse)? in
      requests.append(request)
      return script.isEmpty ? nil : script.removeFirst()
    }
    guard let next else { throw URLError(.badServerResponse) }
    return try next(request)
  }
}

@MainActor
private struct Harness {
  let container: ModelContainer
  let transport: ScriptedTransport
  let refresher: SyncStoreFeedRefresher

  init(_ script: [@Sendable (URLRequest) throws -> HTTPTransportResponse], etag: String? = nil) throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    container.mainContext.insert(Feed(normalizedURL: feedID, etag: etag))
    try container.mainContext.save()
    transport = ScriptedTransport(script)
    refresher = SyncStoreFeedRefresher(
      client: FeedFetchingClient(transport: transport),
      library: FeedLibraryWriter(modelContainer: container),
      now: { t0 })
  }

  /// A fresh context, so we read what the background writer saved.
  func items() throws -> [Item] {
    try ModelContext(container).fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)]))
  }

  func feed() throws -> Feed? {
    try ModelContext(container).fetch(FetchDescriptor<Feed>()).first
  }

  func refresh() async throws {
    try await refresher.refresh(RefreshFeed(id: feedID, url: feedURL))
  }
}

@MainActor
struct FeedRefreshPipelineTests {
  @Test func okResponseInsertsItemsAndUpdatesFeed() async throws {
    let h = try Harness([{ _ in http(200, rss([("1", "One"), ("2", "Two")]), headers: ["ETag": "\"v1\""]) }])
    try await h.refresh()
    let items = try h.items()
    #expect(items.map(\.title) == ["One", "Two"])
    #expect(items.allSatisfy { $0.feed?.normalizedURL == feedID && $0.firstSeenAt == t0 })
    #expect(items.first?.summary == "Summary 1")
    let feed = try #require(try h.feed())
    #expect(feed.title == "Channel A")
    #expect(feed.etag == "\"v1\"")
    #expect(feed.lastSuccessfulFetch == t0)
  }

  @Test func notModifiedOnlyUpdatesValidatorsAndLastSuccess() async throws {
    let h = try Harness([{ _ in http(304, headers: ["ETag": "\"v2\""]) }], etag: "\"v1\"")
    try await h.refresh()
    #expect(h.transport.requests.first?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
    let feed = try #require(try h.feed())
    #expect(feed.etag == "\"v2\"")
    #expect(feed.lastSuccessfulFetch == t0)
    #expect(feed.title == nil)
    #expect(try h.items().isEmpty)
  }

  @Test func existingItemIsUpdatedNotDuplicated() async throws {
    let h = try Harness([
      { _ in http(200, rss([("1", "One")])) },
      { _ in http(200, rss([("1", "One (edited)"), ("2", "Two")])) },
    ])
    try await h.refresh()
    try await h.refresh()
    #expect(try h.items().map(\.title) == ["One (edited)", "Two"])
  }

  @Test func demotedItemStaysReferenceOnly() async throws {
    let h = try Harness([
      { _ in http(200, rss([("1", "One")])) },
      { _ in http(200, rss([("1", "One again")])) },
    ])
    try await h.refresh()
    let context = ModelContext(h.container)
    let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
    item.storeFullContent(html: "<p>body</p>", imageURL: "https://a.example/i.png")
    item.demoteToReferenceOnly()
    try context.save()

    try await h.refresh()
    let after = try #require(try h.items().first)
    #expect(after.retentionStatus == .referenceOnly)
    #expect(after.contentHTML == nil && after.imageURL == nil)
    #expect(after.title == "One again")  // light metadata still refreshes
  }

  @Test func unsubscribeDuringFetchWritesNothing() async throws {
    let box = ContainerBox()
    let h = try Harness([{ _ in
      // The user unsubscribes while the request is in flight.
      let context = ModelContext(box.container!)
      for feed in try context.fetch(FetchDescriptor<Feed>()) { context.delete(feed) }
      try context.save()
      return http(200, rss([("1", "One")]))
    }])
    box.container = h.container
    try await h.refresh()
    #expect(try h.feed() == nil)
    #expect(try h.items().isEmpty)
  }

  @Test func classifyMapsFetchAndTransportErrors() {
    let c = FeedRefreshPipeline.classify
    #expect(c(FeedFetchError.httpStatus(503)) == .httpStatus(503))
    #expect(c(FeedFetchError.parse("bad")) == .parse)
    #expect(c(FeedFetchError.tls(nil)) == .tls)
    #expect(c(URLError(.timedOut)) == .timeout)
    #expect(c(URLError(.cannotFindHost)) == .dns)
    #expect(c(CocoaError(.fileNoSuchFile)) == .other)
  }

  @Test func coordinatorRecordsClassifiedFailurePerFeed() async throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    container.mainContext.insert(Feed(normalizedURL: feedID))
    try container.mainContext.save()
    let health = InMemoryRefreshHealthStore()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(503) }]),
      healthStore: health,
      now: { t0 })
    let report = await coordinator.refresh(.launch)
    #expect(report.failed == [feedID: .httpStatus(503)])
    #expect(health.health(for: feedID).consecutiveFailures == 1)
  }
}

private final class ContainerBox: @unchecked Sendable {
  var container: ModelContainer?
}
