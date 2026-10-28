import FeedFetching
import FeedRefreshPipeline
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import FirstRunRefresh
import Testing
@testable import OnboardingLibrary
@testable import RefreshCoordinator

// AUR-74 / AUR-79: when first run ends with feeds in the library, one RefreshCoordinator pass
// stores their items, so the first home/Today isn't empty. Integration: the real FirstRunLibrary
// writes, FirstRunRefresh over the real library read, and the production coordinator
// (FeedRefreshPipeline) over an in-memory store and a fake transport. The rule itself (once,
// empty library, failed read, a second end in flight) is FirstRunRefreshRuleTests (Linux too).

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

/// Reports of the first-run refreshes the library asked for.
@MainActor
private final class RefreshLog {
  var reports: [RefreshReport] = []
}

@MainActor
private final class Harness {
  let container: ModelContainer
  let server = FeedServer()
  let coordinator: RefreshCoordinator
  let refreshes = RefreshLog()
  let library: FirstRunLibrary
  let firstRun: FirstRunRefresh

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let coordinator = FeedRefreshPipeline.makeCoordinator(container: container, transport: server)
    self.coordinator = coordinator
    let refreshes = refreshes
    library = FirstRunLibrary(
      context: container.mainContext, client: FeedFetchingClient(transport: server))
    // The app's wiring (FirstRunComposition): one `.firstRunFinished` pass on the coordinator.
    firstRun = FirstRunRefresh(
      presence: LibrarySubscriptionPresence(context: container.mainContext),
      refreshLibrary: { refreshes.reports.append(await coordinator.refresh(.firstRunFinished)) })
  }

  /// Ends first run and waits for the pass it started, if any.
  func endFirstRun() async {
    firstRun.firstRunDidEnd()
    await firstRun.pass?.value
  }

  /// Puts a feed in the store, as sync (or an earlier session) would.
  func seed(_ url: String) throws {
    container.mainContext.insert(Feed(normalizedURL: url))
    try container.mainContext.save()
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
    await h.endFirstRun()

    #expect(try h.itemTitles(feed: feed) == ["Example 1", "Example 2"])
  }

  @Test func opmlImportedFeedsHaveItemsAfterOnboardingFinishes() async throws {
    let h = try Harness()
    h.server.serve("https://a.example/feed", title: "A", guids: ["1"])
    h.server.serve("https://b.example/feed", title: "B", guids: ["1", "2"])
    let opml = """
      <?xml version="1.0"?><opml version="2.0"><head/><body>
      <outline text="A" xmlUrl="https://a.example/feed"/>
      <outline text="B" xmlUrl="https://b.example/feed"/>
      </body></opml>
      """
    try await h.library.importOPML(Data(opml.utf8))
    #expect(h.server.requestedURLs.isEmpty)  // import itself never fetches
    await h.endFirstRun()
    #expect(h.refreshes.reports.count == 1)
    let report = try #require(h.refreshes.reports.first)

    #expect(report.trigger == .firstRunFinished)
    #expect(report.succeeded == ["https://a.example/feed", "https://b.example/feed"])
    #expect(try h.itemTitles(feed: "https://a.example/feed") == ["A 1"])
    #expect(try h.itemTitles(feed: "https://b.example/feed") == ["B 1", "B 2"])
  }

  /// PQ1 (Osniel, AUR-79): a non-empty library refreshes once at dismissal even when every feed
  /// was already there (e.g. synced from another device): the launch refresh may have run first.
  @Test func onlyAlreadySubscribedFeedsRefreshOnce() async throws {
    let h = try Harness()
    let feed = "https://a.example/feed"
    h.server.serve(feed, title: "A", guids: ["1"])
    h.container.mainContext.insert(Feed(normalizedURL: feed))
    try h.container.mainContext.save()
    try await h.library.subscribe(URL(string: feed)!)
    try await h.library.importOPML(Data(
      #"<?xml version="1.0"?><opml version="2.0"><head/><body><outline text="A" xmlUrl="https://a.example/feed"/></body></opml>"#
        .utf8))
    #expect(h.server.requestedURLs.isEmpty)
    await h.endFirstRun()
    await h.endFirstRun()
    #expect(h.refreshes.reports.count == 1)
    #expect(h.refreshes.reports.first?.succeeded == [feed])
    #expect(h.server.requests(for: feed) == 1)
  }

  /// PQ1 (Osniel, AUR-79): the gate timed out, onboarding showed, sync then delivered a library
  /// and the user dismissed with nothing added: one pass fetches the synced feeds.
  @Test func timeoutThenSyncedLibraryDismissedWithNothingAddedRefreshesOnce() async throws {
    let h = try Harness()
    let synced = "https://synced.example/feed"
    h.server.serve(synced, title: "Synced", guids: ["1", "2"])
    // Sync lands after the timeout showed onboarding; nothing is added through first run.
    h.container.mainContext.insert(Feed(normalizedURL: synced))
    try h.container.mainContext.save()

    await h.endFirstRun()
    await h.endFirstRun()

    #expect(h.refreshes.reports.count == 1)
    let report = try #require(h.refreshes.reports.first)
    #expect(report.trigger == .firstRunFinished)
    #expect(report.succeeded == [synced])
    #expect(h.server.requests(for: synced) == 1)
    #expect(try h.itemTitles(feed: synced) == ["Synced 1", "Synced 2"])
  }

  /// PQ1: first run ending with an empty library (nothing added, nothing synced) runs no refresh.
  @Test func emptyLibraryEndRunsNoRefresh() async throws {
    let h = try Harness()
    await h.endFirstRun()
    #expect(h.refreshes.reports.isEmpty)
    #expect(h.server.requestedURLs.isEmpty)
  }

  /// A refresh already in flight (here: a launch pass over a feed sync brought in) is joined,
  /// not run twice; the new feed still gets its items.
  @Test func refreshInFlightIsJoinedNotDuplicated() async throws {
    let h = try Harness()
    let synced = "https://synced.example/feed"
    let added = "https://example.com/feed.xml"
    h.server.serve(synced, title: "Synced", guids: ["1"])
    h.server.serve(added, title: "Example", guids: ["1"])
    h.container.mainContext.insert(Feed(normalizedURL: synced))
    try h.container.mainContext.save()
    h.server.hold(synced)
    let coordinator = h.coordinator
    let launch = Task { await coordinator.refresh(.launch) }
    try await eventually { h.server.waitingCount(synced) == 1 }

    try await h.library.subscribe(URL(string: added)!)
    h.firstRun.firstRunDidEnd()
    try await eventually { await coordinator.batchWaiterCount == 2 }
    h.server.release(synced)

    _ = await launch.value
    await h.firstRun.pass?.value
    #expect(h.refreshes.reports.count == 1)
    let report = try #require(h.refreshes.reports.first)
    #expect(report.succeeded == [synced, added])
    #expect(h.server.requests(for: synced) == 1)  // no duplicate pass
    #expect(h.server.requests(for: added) == 2)  // subscribe + the catch-up fetch
    #expect(try h.itemTitles(feed: synced) == ["Synced 1"])
    #expect(try h.itemTitles(feed: added) == ["Example 1"])
  }

  // MARK: - AUR-79: onboarding skipped because the library already has feeds

  /// Tracer (AUR-79 AC): the gate skipped onboarding because sync delivered a library; nothing
  /// was added locally, yet one `.firstRunFinished` pass stores the synced feeds' items.
  @Test func existingLibrarySkipRefreshesSyncedFeedsOnce() async throws {
    let h = try Harness()
    let synced = "https://synced.example/feed"
    h.server.serve(synced, title: "Synced", guids: ["1", "2"])
    try h.seed(synced)

    await h.endFirstRun()
    await h.endFirstRun()

    #expect(h.refreshes.reports.count == 1)
    let report = try #require(h.refreshes.reports.first)
    #expect(report.trigger == .firstRunFinished)
    #expect(report.succeeded == [synced])
    #expect(h.server.requests(for: synced) == 1)
    #expect(try h.itemTitles(feed: synced) == ["Synced 1", "Synced 2"])
  }

  /// AUR-79: a pass already running (the launch refresh) is joined, not duplicated.
  @Test func existingLibrarySkipJoinsRefreshInFlight() async throws {
    let h = try Harness()
    let synced = "https://synced.example/feed"
    h.server.serve(synced, title: "Synced", guids: ["1"])
    h.container.mainContext.insert(Feed(normalizedURL: synced))
    try h.container.mainContext.save()
    h.server.hold(synced)
    let coordinator = h.coordinator
    let launch = Task { await coordinator.refresh(.launch) }
    try await eventually { h.server.waitingCount(synced) == 1 }

    h.firstRun.firstRunDidEnd()
    try await eventually { await coordinator.batchWaiterCount == 2 }
    h.server.release(synced)

    _ = await launch.value
    await h.firstRun.pass?.value
    #expect(h.refreshes.reports.count == 1)
    #expect(h.refreshes.reports.first?.succeeded == [synced])
    #expect(h.server.requests(for: synced) == 1)  // no duplicate pass
    #expect(try h.itemTitles(feed: synced) == ["Synced 1"])
  }
}
