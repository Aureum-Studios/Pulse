import FeedFetching
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
import TodayComposer
@testable import WidgetBridge
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-55 end to end: the production coordinator writes refresh
// results to SyncStore, then its post-refresh step (the widget hand-off) composes Today from that
// store, writes the widget snapshot and reloads the Today widget's timelines.

private final class ReloadSpy: WidgetTimelineReloading, @unchecked Sendable {
  private let lock = NSLock()
  private var kinds: [String] = []
  var reloadedKinds: [String] { lock.withLock { kinds } }
  func reloadTimelines(ofKind kind: String) { lock.withLock { kinds.append(kind) } }
}

private extension TodayWidgetSnapshot {
  var itemIDs: [String] { [hero?.itemID].compactMap { $0 } + cards.map(\.itemID) }
}

private let goodID = "https://good.example/feed"
private let badID = "https://bad.example/feed"

/// The good host serves two items; any other host answers 503.
private struct GoodAndBadTransport: HTTPTransport {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    guard let url = request.url else { throw URLError(.badURL) }
    let ok = url.host == URL(string: goodID)!.host
    return HTTPTransportResponse(
      data: ok ? rss([("1", "One"), ("2", "Two")], channelTitle: "Good") : Data(),
      response: HTTPURLResponse(
        url: url, statusCode: ok ? 200 : 503, httpVersion: "HTTP/1.1",
        headerFields: ok ? ["Content-Type": "application/rss+xml"] : [:])!)
  }
}

@MainActor
struct TodayWidgetHandOffTests {
  @Test func refreshWritesTheTodaySnapshotAndReloadsTheWidget() async throws {
    let container = try makeContainer()
    let store = InMemoryWidgetSnapshotStore()
    let reloader = ReloadSpy()
    let bridge = FeedRefreshPipeline.todayWidgetBridge(
      container: container, store: store, reloader: reloader, clock: FixedTodayClock(t0))
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, rss([("1", "One"), ("2", "Two")])) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: RecordingBadge(), widgets: bridge))

    #expect(try store.read() == nil)
    _ = await coordinator.refresh(.launch)
    await bridge.waitUntilIdle()  // r3 B5: the hand-off schedules the update

    let snapshot = try #require(try store.read())
    let stored = try ModelContext(container).fetch(FetchDescriptor<Item>()).map(\.id)
    #expect(Set(snapshot.itemIDs) == Set(stored))
    #expect(snapshot.itemIDs.count == 2)
    #expect(Set(([snapshot.hero] + snapshot.cards.map(Optional.some)).compactMap { $0?.title }) == ["One", "Two"])
    #expect(snapshot.hero.map { $0.feedID } == feedID)
    #expect(snapshot.hero?.source == "Channel A")
    #expect(snapshot.generatedAt == t0)
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  /// A failing feed doesn't keep the others' new items out of the widget (AUR-46 / AUR-73 shape).
  @Test func aFailingFeedDoesNotKeepTheOthersItemsOutOfTheSnapshot() async throws {
    let container = try makeContainer(feeds: [goodID, badID])
    let store = InMemoryWidgetSnapshotStore()
    let reloader = ReloadSpy()
    let bridge = FeedRefreshPipeline.todayWidgetBridge(
      container: container, store: store, reloader: reloader, clock: FixedTodayClock(t0))
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container, transport: GoodAndBadTransport(), now: { t0 },
      postRefresh: PostRefreshDependencies(widgets: bridge))

    let report = await coordinator.refresh(.launch)
    await bridge.waitUntilIdle()

    #expect(report.succeeded == [goodID])
    let snapshot = try #require(try store.read())
    #expect(snapshot.itemIDs.count == 2)
    #expect(([snapshot.hero].compactMap { $0 } + snapshot.cards).allSatisfy { $0.feedID == goodID })
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  /// Read items leave the widget at the next refresh; with nothing unread it shows "all caught up".
  @Test func readItemsLeaveTheSnapshotAtTheNextRefresh() async throws {
    let container = try makeContainer()
    let store = InMemoryWidgetSnapshotStore()
    let bridge = FeedRefreshPipeline.todayWidgetBridge(
      container: container, store: store, reloader: ReloadSpy(), clock: FixedTodayClock(t0))
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([
        { _ in http(200, rss([("1", "One")])) },
        { _ in http(304) },
      ]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(widgets: bridge))
    _ = await coordinator.refresh(.launch)
    await bridge.waitUntilIdle()
    #expect(try store.read()?.itemIDs.count == 1)

    let context = ModelContext(container)
    let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
    context.insert(ItemState(itemID: item.id, isRead: true, readChangedAt: t0))
    try context.save()
    _ = await coordinator.refresh(.pullToRefresh)
    await bridge.waitUntilIdle()

    let snapshot = try #require(try store.read())
    #expect(snapshot.itemIDs.isEmpty)
    #expect(snapshot.emptyState == .allCaughtUp)
  }

  /// r3 X2 (B5 / B9): Retry Now returns while its post-refresh step's thumbnail download is held;
  /// the text-only snapshot is already written, and the thumbnail follows in a second write.
  @Test func retryNowReturnsWhileAThumbnailDownloadIsHeld() async throws {
    let container = try makeContainer()
    let store = InMemoryWidgetSnapshotStore()
    let downloads = HeldDownloads()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("X2-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let bridge = FeedRefreshPipeline.todayWidgetBridge(
      container: container, store: store, reloader: ReloadSpy(),
      thumbnails: ThumbnailPrefetcher(
        store: FileThumbnailStore(container: directory, fetcher: downloads, processor: SniffingThumbnailProcessor())),
      clock: FixedTodayClock(t0))
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, imageRSS) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(widgets: bridge))

    let done = Flag()
    let retry = Task {
      _ = await coordinator.refresh(.retryNow(feedID: feedID))
      done.set()
    }
    let returned = await soon { done.isSet }
    let downloadHeld = await soon { await downloads.waiting == 1 }
    let textWritten = try store.read()?.hero.map { $0.itemID } != nil
    let thumbnailBeforeRelease = try store.read()?.hero?.thumbnailFileName
    await downloads.release()
    await retry.value
    await bridge.waitUntilIdle()

    #expect(returned, "Retry Now waited for a thumbnail download")
    #expect(downloadHeld)
    #expect(textWritten)
    #expect(thumbnailBeforeRelease == nil)
    #expect(try store.read()?.hero?.thumbnailFileName == FileThumbnailStore.fileName(for: URL(string: "https://slow.example/a.jpg")!))
  }

  /// r4 B10: a background refresh returns (and the BG task is completed) only after the text
  /// snapshot is written, while the thumbnail download is still held.
  @Test func aBackgroundRefreshReturnsAfterTheTextSnapshotIsWritten() async throws {
    let container = try makeContainer()
    let store = InMemoryWidgetSnapshotStore()
    let downloads = HeldDownloads()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("B10-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let bridge = FeedRefreshPipeline.todayWidgetBridge(
      container: container, store: store, reloader: ReloadSpy(),
      thumbnails: ThumbnailPrefetcher(
        store: FileThumbnailStore(container: directory, fetcher: downloads, processor: SniffingThumbnailProcessor())),
      clock: FixedTodayClock(t0))
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, imageRSS) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(widgets: bridge))

    _ = await coordinator.refresh(.backgroundTask)  // no waitUntilIdle: the snapshot is there now
    let snapshot = try #require(try store.read())
    #expect(snapshot.hero?.itemID != nil)
    #expect(snapshot.hero?.thumbnailFileName == nil)
    #expect(await soon { await downloads.waiting == 1 })
    await downloads.release()
    await bridge.waitUntilIdle()
    #expect(try store.read()?.hero?.thumbnailFileName != nil)
  }

  #if canImport(WidgetKit)
  /// r3 O5: without the app group's container the app gets text-only cards (and a log line).
  @Test func noAppGroupContainerMeansNoThumbnails() async {
    let prefetcher = FeedRefreshPipeline.appGroupThumbnails { nil }
    #expect(await prefetcher.fetch([URL(string: "https://img.example/a.jpg")!]).isEmpty)
  }
  #endif
}

/// One item whose enclosure is an image on a slow host.
private let imageRSS = Data("""
  <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>Channel A</title>\
  <item><guid>1</guid><title>One</title><link>https://a.example/1</link>\
  <enclosure url="https://slow.example/a.jpg" type="image/jpeg" length="10"/></item>\
  </channel></rss>
  """.utf8)

/// Thumbnail downloads held until released (r3 X2).
private actor HeldDownloads: ThumbnailFetching {
  private var held: [CheckedContinuation<Void, Never>] = []
  private var released = false
  var waiting: Int { held.count }

  func release() {
    released = true
    for continuation in held { continuation.resume() }
    held = []
  }

  func fetch(_ url: URL) async throws -> ThumbnailResponse {
    if !released { await withCheckedContinuation { held.append($0) } }
    return ThumbnailResponse(data: Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]), contentType: "image/jpeg")
  }
}

private final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false
  var isSet: Bool { lock.withLock { value } }
  func set() { lock.withLock { value = true } }
}

private func soon(_ condition: @Sendable () async -> Bool) async -> Bool {
  for _ in 0..<2000 {
    if await condition() { return true }
    try? await Task.sleep(nanoseconds: 1_000_000)
  }
  return false
}
