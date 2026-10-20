import FeedFetching
import FeedHealth
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-46: thin end-to-end checks of the production coordinator
// (FeedFetching → SyncStore → post-refresh step) with FeedHealth: one broken feed never stops the
// others' results reaching the store, the badge and the widget hand-off, and however long it keeps
// failing it is never unsubscribed.

private let goodID = "https://good.example/feed"
private let badID = "https://bad.example/feed"
private let goodHost = URL(string: goodID)!.host!
private let badHost = URL(string: badID)!.host!

/// The good feed's host serves two items; the bad feed's host answers 503. Counts requests per host.
private final class TwoHostTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var hits: [String: Int] = [:]
  func requests(to host: String) -> Int { lock.withLock { hits[host] ?? 0 } }

  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    guard let url = request.url else { throw URLError(.badURL) }
    let host = url.host ?? ""
    lock.withLock { hits[host, default: 0] += 1 }
    let ok = host == goodHost
    return HTTPTransportResponse(
      data: ok ? rss([("1", "One"), ("2", "Two")]) : Data(),
      response: HTTPURLResponse(
        url: url, statusCode: ok ? 200 : 503, httpVersion: "HTTP/1.1",
        headerFields: ok ? ["Content-Type": "application/rss+xml"] : [:])!)
  }
}

private final class TestClock: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Date
  init(_ start: Date) { value = start }
  var now: Date { lock.withLock { value } }
  func set(_ date: Date) { lock.withLock { value = date } }
}

@MainActor
struct RefreshHealthSeamTests {
  @Test func aFailingFeedDoesNotKeepTheOthersResultsFromTheStoreOrWidgets() async throws {
    let container = try makeContainer(feeds: [goodID, badID])
    let health = InMemoryRefreshHealthStore()
    let badge = RecordingBadge()
    let widgets = RecordingWidgetBridge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: TwoHostTransport(),
      healthStore: health,
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: badge, widgets: widgets))

    let report = await coordinator.refresh(.launch)

    #expect(report.succeeded == [goodID])
    #expect(report.failed == [badID: .httpStatus(503)])
    let items = try ModelContext(container).fetch(FetchDescriptor<Item>())
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.feed?.normalizedURL == goodID })
    #expect(await badge.updates == [.count(2)])
    #expect(await widgets.handOffs == 1)
    #expect(health.health(for: goodID).isHealthy)
    #expect(health.health(for: badID).consecutiveFailures == 1)
  }

  @Test func aFeedPastTheBannerThresholdStaysSubscribedAndKeepsBeingRetried() async throws {
    let container = try makeContainer(feeds: [goodID, badID])
    let health = InMemoryRefreshHealthStore()
    let transport = TwoHostTransport()
    let clock = TestClock(t0)
    let widgets = RecordingWidgetBridge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: transport,
      healthStore: health,
      now: { clock.now },
      postRefresh: PostRefreshDependencies(badge: RecordingBadge(), widgets: widgets))

    // makeCoordinator takes no tracker, so the default FeedHealth policy applies; the banner is read
    // under that same policy.
    let defaultPolicy = FeedHealthTracker(policy: .default)
    for _ in 0..<6 {
      if let next = health.health(for: badID).nextAttemptAt { clock.set(next) }
      let report = await coordinator.refresh(.backgroundTask)
      #expect(report.failed.keys.sorted() == [badID])
    }

    #expect(transport.requests(to: badHost) == 6)
    #expect(health.health(for: badID).consecutiveFailures == 6)
    #expect(defaultPolicy.banner(for: health.health(for: badID))?.consecutiveFailures == 6)
    let subscribed = try ModelContext(container).fetch(FetchDescriptor<Feed>()).map(\.normalizedURL)
    #expect(Set(subscribed) == [goodID, badID])
    #expect(try await FeedLibraryWriter(modelContainer: container).subscribedFeedIDs().contains(badID))
    #expect(await widgets.handOffs == 6)
  }
}
