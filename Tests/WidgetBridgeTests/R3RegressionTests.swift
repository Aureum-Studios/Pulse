import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

// AUR-55 review r3 (FIX @ 7e7b4e4): regression tests for the reviewer's probes X1, X3 and X4
// (X2 needs the refresh coordinator: FeedRefreshPipelineTests), the surviving mutants M10b, R07
// and R02, and the PQ5 decision (text-only snapshot first, thumbnails in a second write).

private let now = Date(timeIntervalSince1970: 1_791_817_200)
private let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

private func item(_ id: String, minutesAgo: Double, image: String? = nil) -> TodayItem {
  let date = now.addingTimeInterval(-minutesAgo * 60)
  return TodayItem(id: id, feedID: "f1", title: "T-\(id)", published: date, firstSeenAt: date, imageURL: image)
}

private func name(_ url: String) -> String { FileThumbnailStore.fileName(for: URL(string: url)!) }

/// A bridge over a temp app-group container with real file thumbnails and a recording store.
private struct World {
  let container = temporaryDirectory("R3")
  let library: MutableTodayLibrary
  let thumbnails: FileThumbnailStore
  let prefetcher: ThumbnailPrefetcher
  let store = RecordingSnapshotStore()
  let reloader = SpyTimelineReloader()
  let bridge: TodayWidgetBridge

  init(
    _ items: [TodayItem], fetcher: any ThumbnailFetching = FakeThumbnailFetcher(), cardLimit: Int = 5,
    clock: SteppingClock = SteppingClock(now), writeOrder: TodayWidgetWriteOrder = .textFirst
  ) {
    library = MutableTodayLibrary(items)
    thumbnails = FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())
    prefetcher = ThumbnailPrefetcher(store: thumbnails, now: { clock.now })
    bridge = TodayWidgetBridge(
      library: library, store: store, reloader: reloader, clock: FixedTodayClock(now), calendar: utc,
      cardLimit: cardLimit, thumbnails: prefetcher, writeOrder: writeOrder)
  }

  var files: Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: thumbnails.directory.path)) ?? [])
  }

  func remove() { try? FileManager.default.removeItem(at: container) }
}

struct R3BridgeSchedulingTests {
  /// X1 (B5 / B9): a library change returns at once and its snapshot is written while an earlier
  /// update's thumbnail download is still held.
  @Test func aMarkReturnsAndIsWrittenWhileADownloadIsHeld() async throws {
    let fetcher = HeldThumbnailFetcher()
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")], fetcher: fetcher)
    defer { world.remove() }
    let store = world.store

    await world.bridge.refreshDidWrite()
    #expect(await eventually { await fetcher.waiting == 1 })

    world.library.set([])  // "a" was read
    let started = ContinuousClock.now
    await world.bridge.libraryDidChange()
    #expect(ContinuousClock.now - started < .milliseconds(300))

    #expect(await eventually { store.history.last?.emptyState != nil })
    #expect(await fetcher.waiting == 1)  // the download is still held
    await fetcher.release()
    await world.bridge.waitUntilIdle()
    #expect(try store.read()?.emptyState != nil)
  }

  /// r4 B10: the refresh hand-off returns only once the text-only snapshot is written (a
  /// background task is completed right after it), but never waits for a thumbnail download.
  @Test func theRefreshHandOffReturnsAfterTheTextWriteButNotTheDownload() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")])
    let fetcher = HeldThumbnailFetcher()
    let container = temporaryDirectory("B10")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = RecordingSnapshotStore()
    let bridge = TodayWidgetBridge(
      library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now), calendar: utc,
      thumbnails: ThumbnailPrefetcher(
        store: FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())))

    let returned = ReturnFlag()
    let handOff = Task {
      await bridge.refreshDidWrite()
      returned.set(writesAtReturn: store.history.count)
    }
    #expect(await eventually { await library.arrivedAtGate == 1 })
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(!returned.isSet, "the hand-off returned before the text snapshot was written")
    await library.release(1)
    await handOff.value

    #expect(returned.writesAtReturn == 1)
    #expect(store.history.first?.hero?.itemID == "a")
    #expect(store.history.first?.hero?.thumbnailFileName == nil)
    #expect(await eventually { await fetcher.waiting == 1 })  // returned with the download still held
    await fetcher.release()
    await bridge.waitUntilIdle()
    #expect(store.history.last?.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
  }

  /// r4 B10: marks keep only scheduling: a library change returns while its compose is held.
  @Test func aLibraryChangeOnlySchedules() async throws {
    let library = GatedTodayLibrary(hold: [1])
    await library.set([item("a", minutesAgo: 1)])
    let store = InMemoryWidgetSnapshotStore()
    let bridge = TodayWidgetBridge(library: library, store: store, reloader: SpyTimelineReloader(), clock: FixedTodayClock(now))
    await bridge.libraryDidChange()  // would hang here if it awaited the held compose
    #expect(await eventually { await library.arrivedAtGate == 1 })
    #expect(store.writeCount == 0)
    await library.release(1)
    await bridge.waitUntilIdle()
    #expect(store.writeCount == 1)
  }
}

struct R3PQ5WriteOrderTests {
  /// PQ5 1: the text-only snapshot is written and reloaded first; the snapshot with thumbnails
  /// follows in a second write, reloading because it changed; a later identical compose rewrites
  /// without reloading.
  @Test func bothWritesHappenTextFirstThenThumbnails() async throws {
    let fetcher = HeldThumbnailFetcher()
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg"), item("b", minutesAgo: 2)], fetcher: fetcher)
    defer { world.remove() }

    let first = try await world.bridge.update()

    #expect(first.hero?.itemID == "a" && first.hero?.thumbnailFileName == nil)
    #expect(world.store.history == [first])
    #expect(world.reloader.reloadedKinds.count == 1)
    #expect(await eventually { await fetcher.waiting == 1 })  // download pending after the write

    await fetcher.release()
    await world.bridge.waitUntilIdle()

    let history = world.store.history
    #expect(history.count == 2)
    #expect(history.last?.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
    #expect(history.last?.itemIDs == ["a", "b"])
    #expect(world.reloader.reloadedKinds.count == 2)

    _ = try await world.bridge.update()  // already stored: one write, same content
    await world.bridge.waitUntilIdle()
    #expect(world.store.history.count == 3)
    #expect(world.store.history.last?.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
    #expect(world.reloader.reloadedKinds.count == 2)
    #expect(await fetcher.requests == ["https://img.example/a.jpg"])
  }

  /// PQ5 2: a newer mark lands while the older compose's downloads are pending; the older
  /// thumbnail write is dropped and never replaces the newer snapshot.
  @Test func aStaleThumbnailWriteIsDropped() async throws {
    let fetcher = HeldThumbnailFetcher()
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg"), item("b", minutesAgo: 2)], fetcher: fetcher)
    defer { world.remove() }

    _ = try await world.bridge.update()
    #expect(await eventually { await fetcher.waiting == 1 })
    world.library.set([item("b", minutesAgo: 2)])  // "a" was read
    let newer = try await world.bridge.update()

    await fetcher.release()
    await world.bridge.waitUntilIdle()

    #expect(world.store.history.count == 2)
    #expect(try world.store.read() == newer)
    #expect(newer.itemIDs == ["b"])
  }

  /// PQ5 2, refresh flavour: a newer refresh that keeps the same card still gets its thumbnail,
  /// through its own compose; the old compose's write is dropped.
  @Test func aNewerComposeGetsItsOwnThumbnailWrite() async throws {
    let fetcher = HeldThumbnailFetcher()
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")], fetcher: fetcher)
    defer { world.remove() }

    _ = try await world.bridge.update()
    #expect(await eventually { await fetcher.waiting == 1 })
    world.library.set([item("a", minutesAgo: 1, image: "https://img.example/a.jpg"), item("n", minutesAgo: 0.5)])
    _ = try await world.bridge.update()  // joins the pending download
    await fetcher.release()
    await world.bridge.waitUntilIdle()

    let history = world.store.history
    #expect(history.count == 3)  // text, newer text, newer thumbnails (the old one dropped)
    #expect(history.last?.itemIDs == ["a", "n"])  // the hero prefers an imaged item
    #expect(history.last?.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
    #expect(await fetcher.requests == ["https://img.example/a.jpg"])
  }

  /// PQ5 3 / X3 (B5): a dead URL is fetched once across several updates (failure cache), then
  /// again only after its backoff, which doubles.
  @Test func aDeadURLIsFetchedOnceAcrossSeveralUpdates() async throws {
    let fetcher = FakeThumbnailFetcher { _ in nil }
    let clock = SteppingClock(now)
    let world = World([item("a", minutesAgo: 1, image: "https://dead.example/a.jpg")], fetcher: fetcher, clock: clock)
    defer { world.remove() }

    for _ in 0..<5 {
      await world.bridge.libraryDidChange()
      await world.bridge.waitUntilIdle()
    }
    #expect(fetcher.requests.count == 1)
    #expect(world.store.history.count == 5)  // text-only each time; no second write
    #expect(world.reloader.reloadedKinds.count == 1)

    clock.advance(by: ThumbnailPrefetcher.defaultInitialBackoff + 1)
    _ = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(fetcher.requests.count == 2)

    clock.advance(by: ThumbnailPrefetcher.defaultInitialBackoff + 1)  // backoff is now 2x
    _ = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(fetcher.requests.count == 2)

    clock.advance(by: ThumbnailPrefetcher.defaultInitialBackoff)
    _ = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(fetcher.requests.count == 3)
  }

  /// The write-order switch's other position writes once, with thumbnails.
  @Test func afterThumbnailsWritesOnceWithThumbnails() async throws {
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")], writeOrder: .afterThumbnails)
    defer { world.remove() }
    let snapshot = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(snapshot.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
    #expect(world.store.history == [snapshot])
  }
}

struct R3PrefetcherTests {
  /// B5: a fetch waits at most the deadline; the download keeps going and lands later.
  @Test func aFetchWaitsAtMostTheDeadline() async throws {
    let fetcher = HeldThumbnailFetcher()
    let container = temporaryDirectory("Deadline")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())
    let prefetcher = ThumbnailPrefetcher(store: store, deadline: .milliseconds(50))
    let url = URL(string: "https://img.example/slow.jpg")!

    let started = ContinuousClock.now
    let names = await prefetcher.fetch([url])
    #expect(names.isEmpty)
    #expect(ContinuousClock.now - started < .seconds(5))

    _ = await prefetcher.fetch([url])  // joins the running download
    #expect(await fetcher.requests.count == 1)
    await fetcher.release()
    #expect(await eventually { await prefetcher.storedNames(for: [url])[url] != nil })
  }

  /// O9: prune keeps going after a failed delete and reports every failure.
  @Test func pruneContinuesAfterADeleteErrorAndAggregates() throws {
    let container = temporaryDirectory("Prune")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = FileThumbnailStore(
      container: container, fetcher: FakeThumbnailFetcher(), processor: SniffingThumbnailProcessor(),
      maxBytes: FileThumbnailStore.defaultMaxBytes
    ) { url in
      if url.lastPathComponent.hasPrefix("locked") { throw FakeFailure() }
      try FileManager.default.removeItem(at: url)
    }
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    for file in ["a.jpg", "locked1.jpg", "b.jpg", "locked2.jpg", "keep.jpg"] {
      try Data([1]).write(to: store.directory.appendingPathComponent(file))
    }

    #expect(throws: ThumbnailPruneError(failedNames: ["locked1.jpg", "locked2.jpg"])) {
      try store.prune(keeping: ["keep.jpg"])
    }
    let left = Set(try FileManager.default.contentsOfDirectory(atPath: store.directory.path))
    #expect(left == ["keep.jpg", "locked1.jpg", "locked2.jpg"])
  }
}

struct R3MutantTests {
  /// M10b (B8): with cardLimit 1 only the hero and one card are downloaded.
  @Test func cardLimitOneFetchesTheHeroAndOneCard() async throws {
    let fetcher = FakeThumbnailFetcher()
    let world = World(
      (1...4).map { item("i\($0)", minutesAgo: Double($0), image: "https://img.example/\($0).jpg") },
      fetcher: fetcher, cardLimit: 1)
    defer { world.remove() }
    _ = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(Set(fetcher.requests) == ["https://img.example/1.jpg", "https://img.example/2.jpg"])
    #expect(fetcher.requests.count == 2)
    #expect(world.store.history.last?.itemIDs == ["i1", "i2"])
  }

  /// R07 (B8): a failing prune doesn't fail the update: written, reloaded, returned.
  @Test func aFailingPruneStillWritesAndReloads() async throws {
    let store = RecordingSnapshotStore()
    let reloader = SpyTimelineReloader()
    let bridge = TodayWidgetBridge(
      library: FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1, image: "https://img.example/a.jpg")]),
      store: store, reloader: reloader, clock: FixedTodayClock(now), calendar: utc,
      thumbnails: ThumbnailPrefetcher(store: PruneFailingThumbnailStore()))

    let snapshot = try await bridge.update()

    #expect(store.history == [snapshot])
    #expect(snapshot.hero?.thumbnailFileName == name("https://img.example/a.jpg"))
    #expect(reloader.reloadedKinds == [TodayWidgetKind.today])
  }

  /// R02 (B8): a failed write prunes nothing; the previous snapshot's thumbnails stay on disk.
  @Test func aFailedWriteKeepsThePreviousThumbnails() async throws {
    let world = World([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")])
    defer { world.remove() }
    _ = try await world.bridge.update()
    await world.bridge.waitUntilIdle()
    #expect(world.files == [name("https://img.example/a.jpg")])

    world.library.set([item("b", minutesAgo: 0.5, image: "https://img.example/b.jpg")])
    world.store.setFailsWrites(true)
    await #expect(throws: FakeFailure.self) { try await world.bridge.update() }
    await world.bridge.waitUntilIdle()

    #expect(world.files.contains(name("https://img.example/a.jpg")))
    #expect(world.reloader.reloadedKinds.count == 2)  // a's text and thumbnail writes only
  }
}

struct R3RequestPolicyTests {
  /// X4 (B6): the reviewer's eight hosts are never fetched.
  @Test(arguments: [
    "127.0.0.1", "localhost:8080", "169.254.169.254", "10.0.0.1", "192.168.1.1", "[::1]", "printer.local", "0.0.0.0",
  ])
  func reviewerHostsAreRefused(_ host: String) {
    #expect(ThumbnailRequestPolicy.sourceURL("http://\(host)/a.jpg") == nil)
    #expect(ThumbnailRequestPolicy.sourceURL("https://\(host)/a.jpg") == nil)
  }

  @Test(arguments: [
    "https://100.64.0.1/a.jpg", "https://100.127.255.255/a.jpg", "https://172.16.0.1/a.jpg", "https://172.31.255.255/a.jpg",
    "https://192.0.0.8/a.jpg", "https://198.18.0.1/a.jpg", "https://224.0.0.1/a.jpg", "https://239.255.255.250/a.jpg",
    "https://255.255.255.255/a.jpg", "https://127.255.0.1/a.jpg", "https://2130706433/a.jpg", "https://0x7f.0.0.1/a.jpg",
    "https://0x7f000001/a.jpg", "https://127.1/a.jpg", "https://010.0.0.1/a.jpg", "https://[fe80::1]/a.jpg",
    "https://[fc00::1]/a.jpg", "https://[fd12:3456::1]/a.jpg", "https://[ff02::1]/a.jpg", "https://[::]/a.jpg",
    "https://[::ffff:127.0.0.1]/a.jpg", "https://[::ffff:7f00:1]/a.jpg", "https://[64:ff9b::7f00:1]/a.jpg",
    "https://[2001:db8::1]/a.jpg", "https://[2002:7f00:1::1]/a.jpg", "https://[2001::1]/a.jpg", "https://intranet/a.jpg",
    "https://foo.localhost/a.jpg", "https://LOCALHOST./a.jpg", "https://nas.local./a.jpg", "https://router.home.arpa/a.jpg",
    "https://db.internal/a.jpg", "ftp://img.example.com/a.jpg", "data:image/png;base64,AA", "file:///etc/passwd",
    "https://img.example.com:8080/a.jpg", "http://img.example.com:22/a.jpg",
  ])
  func privateAndOddHostsAreRefused(_ raw: String) {
    #expect(ThumbnailRequestPolicy.sourceURL(raw) == nil)
  }

  @Test(arguments: [
    "https://img.example.com/a.jpg", "http://cdn.example.org/a.png", "https://93.184.216.34/a.jpg",
    "https://8.8.8.8/a.jpg", "https://[2606:4700:4700::1111]/a.jpg", "https://IMG.Example.COM./a.jpg",
    "https://img.example.com:443/a.jpg", "http://img.example.com:80/a.jpg", "https://172.32.0.1/a.jpg",
    "https://100.128.0.1/a.jpg", "https://xn--bcher-kva.example/a.jpg",
  ])
  func publicHostsAreAllowed(_ raw: String) {
    #expect(ThumbnailRequestPolicy.sourceURL(raw) != nil)
  }

  /// B6: redirects are held to the same rule, and lose any credentials.
  @Test func redirectsFollowTheSameRule() {
    #expect(ThumbnailRequestPolicy.requestTarget(URL(string: "http://169.254.169.254/latest/meta-data/")) == nil)
    #expect(ThumbnailRequestPolicy.requestTarget(URL(string: "https://[::1]/a.jpg")) == nil)
    #expect(ThumbnailRequestPolicy.requestTarget(URL(string: "file:///etc/passwd")) == nil)
    #expect(ThumbnailRequestPolicy.requestTarget(nil) == nil)
    #expect(
      ThumbnailRequestPolicy.requestTarget(URL(string: "https://u:p@cdn.example.com/a.jpg"))?.absoluteString
        == "https://cdn.example.com/a.jpg")
  }

  /// The production decode allowlist is exactly the five formats the review names.
  @Test func theDecodeAllowlistIsJPEGPNGGIFHEICAndWebP() {
    #expect(ThumbnailImageFormat.allowedTypeIdentifiers == [
      "public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp", "public.heic", "public.heif",
    ])
  }
}

/// Records when a call returned and how many writes had happened by then.
private final class ReturnFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var writes: Int?
  var isSet: Bool { lock.withLock { writes != nil } }
  var writesAtReturn: Int? { lock.withLock { writes } }
  func set(writesAtReturn: Int) { lock.withLock { writes = writesAtReturn } }
}
