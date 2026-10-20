import FeedFetching
import FeedRefreshPipeline
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
@testable import OnboardingLibrary

// AUR-74: when first run finishes with new feeds, one RefreshCoordinator pass stores their items,
// so the first home/Today isn't empty. Real FirstRunLibrary + the production coordinator
// (FeedRefreshPipeline) over an in-memory store and a fake transport.

/// Serves fixed bodies by URL and records requests. `hold(_:)` blocks a URL until `release(_:)`.
private final class FeedServer: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var bodies: [String: Data] = [:]
  private var requested: [String] = []
  private var held: Set<String> = []
  private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

  var requestedURLs: [String] { lock.withLock { requested } }
  func requests(for url: String) -> Int { requestedURLs.filter { $0 == url }.count }
  func waitingCount(_ url: String) -> Int { lock.withLock { waiting[url]?.count ?? 0 } }

  func serve(_ url: String, title: String, guids: [String]) {
    let items = guids.map {
      "<item><guid>\($0)</guid><title>\(title) \($0)</title><link>\(url)/\($0)</link></item>"
    }.joined()
    let body = """
      <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>\(title)</title>\
      <link>https://example.com/</link>\(items)</channel></rss>
      """
    lock.withLock { bodies[url] = Data(body.utf8) }
  }

  func hold(_ url: String) { lock.withLock { _ = held.insert(url) } }

  func release(_ url: String) {
    let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
      held.remove(url)
      return waiting.removeValue(forKey: url) ?? []
    }
    continuations.forEach { $0.resume() }
  }

  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    let url = try #require(request.url)
    let key = url.absoluteString
    let mustWait = lock.withLock { () -> Bool in
      requested.append(key)
      return held.contains(key)
    }
    if mustWait {
      await withCheckedContinuation { c in
        let stillHeld = lock.withLock { () -> Bool in
          guard held.contains(key) else { return false }
          waiting[key, default: []].append(c)
          return true
        }
        if !stillHeld { c.resume() }
      }
    }
    guard let body = lock.withLock({ bodies[key] }) else { throw URLError(.cannotFindHost) }
    let response = try #require(
      HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/rss+xml"]))
    return HTTPTransportResponse(data: body, response: response)
  }
}

@MainActor
private final class Harness {
  let container: ModelContainer
  let server = FeedServer()
  let coordinator: RefreshCoordinator
  let library: FirstRunLibrary

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    coordinator = FeedRefreshPipeline.makeCoordinator(container: container, transport: server)
    library = FirstRunLibrary(
      context: container.mainContext,
      client: FeedFetchingClient(transport: server),
      refresh: coordinator)
  }

  /// Read through a fresh context, so we see what the refresh's background writer saved.
  func itemTitles(feed: String) throws -> [String] {
    try ModelContext(container).fetch(FetchDescriptor<Item>())
      .filter { $0.feed?.normalizedURL == feed }
      .compactMap(\.title)
      .sorted()
  }
}

@MainActor
struct FirstRunRefreshTests {
  /// Tracer (AUR-74 AC): after a successful first-run subscribe, the new feed's items are in the
  /// library without a manual refresh.
  @Test func subscribedFeedHasItemsAfterOnboardingFinishes() async throws {
    let h = try Harness()
    let feed = "https://example.com/feed.xml"
    h.server.serve(feed, title: "Example", guids: ["1", "2"])

    try await h.library.subscribe(URL(string: feed)!)
    await h.library.onboardingDidFinish()

    #expect(try h.itemTitles(feed: feed) == ["Example 1", "Example 2"])
  }
}
