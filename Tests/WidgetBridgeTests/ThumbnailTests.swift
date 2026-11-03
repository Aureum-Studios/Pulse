import Foundation
import Testing
import TodayComposer
@testable import WidgetBridge

#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

// AUR-55 PQ2 / r2 B3 (Oct 27): the app downloads thumbnails into the app group's Thumbnails folder
// and the snapshot stores bare local file names, never remote URLs, so widgets never touch the
// network.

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

private struct Setup {
  let container = temporaryDirectory("ThumbnailTests")
  let fetcher: FakeThumbnailFetcher
  let thumbnails: FileThumbnailStore
  let store: FileWidgetSnapshotStore
  let reloader = SpyTimelineReloader()

  init(fetcher: FakeThumbnailFetcher = FakeThumbnailFetcher(), maxBytes: Int = FileThumbnailStore.defaultMaxBytes) {
    self.fetcher = fetcher
    thumbnails = FileThumbnailStore(
      container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor(), maxBytes: maxBytes)
    store = FileWidgetSnapshotStore(directory: container)
  }

  func bridge(_ library: any TodayLibraryProviding, cardLimit: Int = 5, concurrency: Int = 3) -> TodayWidgetBridge {
    TodayWidgetBridge(
      library: library, store: store, reloader: reloader, clock: FixedTodayClock(now), calendar: utc,
      cardLimit: cardLimit, thumbnails: ThumbnailPrefetcher(store: thumbnails, maxConcurrentDownloads: concurrency))
  }

  /// r3 PQ5: updates write text first and add thumbnails in a background second write; this waits
  /// for both and returns what the store holds.
  func settle(_ bridge: TodayWidgetBridge) async throws -> TodayWidgetSnapshot {
    await bridge.waitUntilIdle()
    return try #require(try store.read())
  }

  var files: Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: thumbnails.directory.path)) ?? [])
  }

  func remove() { try? FileManager.default.removeItem(at: container) }
}

struct ThumbnailTests {
  @Test func sha256MatchesTheStandardVectors() {
    #expect(SHA256Hex.digest(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(SHA256Hex.digest(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    let long = Data(String(repeating: "a", count: 1000).utf8)  // several blocks
    #expect(SHA256Hex.digest(of: long) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
  }

  /// Content-addressed by source: `sha256(url).jpg`, so repeat refreshes are idempotent.
  @Test func fileNamesAreTheSourceURLsSHA256() {
    let url = URL(string: "https://img.example/a/B.PNG?s=1")!
    #expect(FileThumbnailStore.fileName(for: url) == SHA256Hex.digest(of: Data(url.absoluteString.utf8)) + ".jpg")
    #expect(FileThumbnailStore.fileName(for: url) == FileThumbnailStore.fileName(for: url))
    #expect(name("https://img.example/a.jpg") != name("https://img.example/b.jpg"))
    #expect(TodayWidgetCard.isSafeThumbnailFileName(FileThumbnailStore.fileName(for: url)))
  }

  @Test func thumbnailsLiveUnderTheContainersThumbnailsFolder() {
    let container = URL(fileURLWithPath: "/tmp/group", isDirectory: true)
    let store = FileThumbnailStore(container: container, fetcher: FakeThumbnailFetcher())
    #expect(store.directory.path == "/tmp/group/Thumbnails")
    #expect(FileThumbnailStore.fileURL(named: "ab.jpg", inContainer: container)?.path == "/tmp/group/Thumbnails/ab.jpg")
  }

  /// A file name is a bare name: anything that could leave the Thumbnails folder is rejected.
  @Test(arguments: ["../x.jpg", "..", ".", "", "a/b.jpg", "/etc/passwd", "a\\b.jpg", "x\u{0}.jpg", "..jpg"])
  func unsafeFileNamesAreRejected(_ raw: String) {
    #expect(!TodayWidgetCard.isSafeThumbnailFileName(raw))
    #expect(FileThumbnailStore.fileURL(named: raw, inContainer: URL(fileURLWithPath: "/tmp/group")) == nil)
  }

  /// Rejected on write (the store throws, nothing is written) and on read (the card is text-only).
  @Test func unsafeFileNamesAreRejectedOnWriteAndRead() throws {
    let dir = temporaryDirectory("UnsafeName")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileWidgetSnapshotStore(directory: dir)
    let bad = TodayWidgetSnapshot(
      generatedAt: now, hero: TodayWidgetCard(itemID: "a", feedID: "f", thumbnailFileName: "../a.jpg", date: now), cards: [])
    #expect(throws: WidgetSnapshotStoreError.unsafeThumbnailFileName) { try store.write(bad) }
    #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))

    var good = bad
    good.hero?.thumbnailFileName = "ok.jpg"
    try store.write(good)
    let raw = try String(contentsOf: store.fileURL, encoding: .utf8).replacingOccurrences(of: "ok.jpg", with: "..\\/a.jpg")
    try raw.write(to: store.fileURL, atomically: true, encoding: .utf8)
    let read = try #require(try store.read())
    #expect(read.hero?.itemID == "a")
    #expect(read.hero?.thumbnailFileName == nil)
  }

  /// The snapshot (and the file the widget reads) holds local file names, never a remote URL.
  @Test func snapshotStoresLocalThumbnailFileNamesNeverRemoteURLs() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: [item("a", minutesAgo: 1, image: "https://img.example/a.png"), item("b", minutesAgo: 2)])

    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    let snapshot = try await setup.settle(bridge)

    #expect(snapshot.hero?.itemID == "a")
    #expect(snapshot.hero?.thumbnailFileName == name("https://img.example/a.png"))
    #expect(snapshot.cards.map(\.thumbnailFileName) == [nil])
    let raw = try String(contentsOf: setup.store.fileURL, encoding: .utf8)
    #expect(!raw.contains("img.example") && !raw.contains("http"))
    let stored = try Data(contentsOf: setup.thumbnails.directory.appendingPathComponent(name("https://img.example/a.png")))
    #expect(stored == jpegBody(URL(string: "https://img.example/a.png")!))
    #expect(setup.fetcher.requests == ["https://img.example/a.png"])
  }

  @Test func anExistingThumbnailIsNotDownloadedAgain() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let library = FakeTodayLibrary(feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1, image: "https://img.example/a.png")])
    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    let first = try await setup.settle(bridge)
    let second = try await bridge.update()  // already stored: in the first write
    #expect(setup.fetcher.requests == ["https://img.example/a.png"])
    #expect(second.hero?.thumbnailFileName == first.hero?.thumbnailFileName)
    #expect(second.hero?.thumbnailFileName != nil)
  }

  /// Two cards with the same image share one download and one file.
  @Test func theSameURLTwiceGivesOneFile() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: [item("a", minutesAgo: 1, image: "https://img.example/same.jpg"), item("b", minutesAgo: 2, image: "https://img.example/same.jpg")])
    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    let snapshot = try await setup.settle(bridge)
    #expect(setup.fetcher.requests == ["https://img.example/same.jpg"])
    #expect(setup.files == [name("https://img.example/same.jpg")])
    #expect(snapshot.hero?.thumbnailFileName == name("https://img.example/same.jpg"))
    #expect(snapshot.cards.map(\.thumbnailFileName) == [name("https://img.example/same.jpg")])
  }

  /// A failed, oversized or non-image download leaves that card text-only; the card still
  /// appears and the snapshot is still written and reloaded.
  @Test func aFailedOversizedOrNonImageDownloadLeavesTheCardTextOnly() async throws {
    let fetcher = FakeThumbnailFetcher { url in
      switch url.lastPathComponent {
      case "fails.jpg": nil
      case "huge.jpg": ThumbnailResponse(data: Data([0xFF, 0xD8, 0xFF]) + Data(repeating: 1, count: 64), contentType: "image/jpeg")
      case "html.jpg": ThumbnailResponse(data: jpegBody(url), contentType: "text/html; charset=utf-8")
      case "lies.jpg": ThumbnailResponse(data: Data("<html>not an image</html>".utf8), contentType: "image/jpeg")
      default: ThumbnailResponse(data: Data([0xFF, 0xD8, 0xFF, 0xE0]), contentType: "image/jpeg")
      }
    }
    let setup = Setup(fetcher: fetcher, maxBytes: 32)
    defer { setup.remove() }
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: ["fails", "huge", "html", "lies", "ok"].enumerated().map {
        item($1, minutesAgo: Double($0 + 1), image: "https://img.example/\($1).jpg")
      })

    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    let snapshot = try await setup.settle(bridge)

    #expect(snapshot.itemIDs == ["fails", "huge", "html", "lies", "ok"])
    let byID = Dictionary(uniqueKeysWithValues: ([snapshot.hero!] + snapshot.cards).map { ($0.itemID, $0.thumbnailFileName) })
    for rejected in ["fails", "huge", "html", "lies"] { #expect(byID[rejected]! == nil, "\(rejected)") }
    #expect(byID["ok"]! == name("https://img.example/ok.jpg"))
    #expect(setup.files == [name("https://img.example/ok.jpg")])
    // Text-first write, then the thumbnail write that added "ok".
    #expect(setup.reloader.reloadedKinds == [TodayWidgetKind.today, TodayWidgetKind.today])
  }

  @Test func theSniffingProcessorAcceptsOnlyImageBytes() {
    let processor = SniffingThumbnailProcessor()
    for image in [
      Data([0xFF, 0xD8, 0xFF, 0xDB]), Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), Data("GIF89a".utf8),
      Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WEBP".utf8), Data([0, 0, 0, 0x18]) + Data("ftypheic".utf8),
    ] { #expect(processor.thumbnailData(from: image) == image) }
    // r3 O10: RIFF is a container; only RIFF/WEBP is an image (not WAVE or AVI). AVIF isn't on
    // the allowlist (``ThumbnailImageFormat``).
    func riff(_ form: String) -> Data { Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data(form.utf8) }
    let avif: Data = Data([0, 0, 0, 0x18]) + Data("ftypavif".utf8)
    let others: [Data] = [
      Data(), Data("<html>".utf8), Data("%PDF-1.7".utf8), Data([0xFF, 0xD8]),
      riff("WAVE"), riff("AVI "), riff("WEB"), avif,
    ]
    for other in others {
      #expect(processor.thumbnailData(from: other) == nil)
    }
  }

  /// Only http(s) sources are fetched, always without credentials.
  @Test func onlyWebSourcesAreFetchedAndNeverWithCredentials() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: [
        item("a", minutesAgo: 1, image: "https://user:pw@img.example/a.jpg"),
        item("b", minutesAgo: 2, image: "file:///etc/passwd"),
        item("c", minutesAgo: 3, image: "javascript:alert(1)"),
      ])
    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    await bridge.waitUntilIdle()
    #expect(setup.fetcher.requests == ["https://img.example/a.jpg"])
  }

  /// Thumbnails the new snapshot no longer references are deleted after the write.
  @Test func unreferencedThumbnailsArePrunedAfterEachWrite() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let library = MutableTodayLibrary([item("a", minutesAgo: 1, image: "https://img.example/a.jpg")])
    let bridge = setup.bridge(library)
    _ = try await bridge.update()
    await bridge.waitUntilIdle()
    #expect(setup.files == [name("https://img.example/a.jpg")])

    library.set([item("b", minutesAgo: 0.5, image: "https://img.example/b.jpg")])
    _ = try await bridge.update()
    await bridge.waitUntilIdle()
    #expect(setup.files == [name("https://img.example/b.jpg")])

    library.set([])
    _ = try await bridge.update()
    await bridge.waitUntilIdle()
    #expect(setup.files.isEmpty)
  }

  /// A snapshot that isn't written (library failure) prunes nothing: the old snapshot's files stay.
  @Test func nothingIsPrunedWhenNoSnapshotIsWritten() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let first = setup.bridge(FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")], items: [item("a", minutesAgo: 1, image: "https://img.example/a.jpg")]))
    _ = try await first.update()
    await first.waitUntilIdle()
    let failing = setup.bridge(FakeTodayLibrary(failure: FakeFailure()))
    await failing.libraryDidChange()
    await failing.waitUntilIdle()
    #expect(setup.files.count == 1)
  }

  /// Bounded: only the hero and the kept cards are downloaded, at most N at a time.
  @Test func onlyTheHeroAndKeptCardsAreDownloadedWithBoundedConcurrency() async throws {
    let setup = Setup(fetcher: FakeThumbnailFetcher(delayNanoseconds: 20_000_000))
    defer { setup.remove() }
    let library = FakeTodayLibrary(
      feeds: [TodayFeed(id: "f1")],
      items: (1...12).map { item("i\($0)", minutesAgo: Double($0), image: "https://img.example/\($0).jpg") })

    let bridge = setup.bridge(library, cardLimit: 5, concurrency: 2)
    _ = try await bridge.update()
    let snapshot = try await setup.settle(bridge)

    #expect(setup.fetcher.requests.count == 6)
    #expect(Set(setup.fetcher.requests) == Set((1...6).map { "https://img.example/\($0).jpg" }))
    #expect(setup.fetcher.peakConcurrency == 2)
    #expect(([snapshot.hero!] + snapshot.cards).allSatisfy { $0.thumbnailFileName != nil })
  }

  /// The thumbnail store's own guarantees, without the bridge.
  @Test func storeWritesAtTheDeterministicPathAndPrunesOnlyUnreferencedFiles() async throws {
    let setup = Setup()
    defer { setup.remove() }
    let a = URL(string: "https://img.example/a.webp")!
    let stored = try #require(await setup.thumbnails.thumbnail(for: a))
    #expect(stored == FileThumbnailStore.fileName(for: a))
    #expect(await setup.thumbnails.thumbnail(for: URL(string: "https://img.example/b.gif")!) != nil)
    try setup.thumbnails.prune(keeping: [stored])
    #expect(setup.files == [stored])
    // Pruning a folder that doesn't exist yet is fine.
    try FileThumbnailStore(container: temporaryDirectory("empty"), fetcher: setup.fetcher).prune(keeping: [])
  }

  #if canImport(ImageIO) && canImport(CoreGraphics)
  /// Production processor: decodes, downsizes to widget size, re-encodes as JPEG; rejects
  /// non-images and images over the pixel cap.
  @Test func theImageIOProcessorDownscalesAndRejects() throws {
    func png(width: Int, height: Int) throws -> Data {
      let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      let image = try #require(context.makeImage())
      let data = NSMutableData()
      let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
      CGImageDestinationAddImage(destination, image, nil)
      #expect(CGImageDestinationFinalize(destination))
      return data as Data
    }
    let processor = ImageIOThumbnailProcessor(maxPixelSize: 64, maxSourcePixels: 1_000_000)
    let out = try #require(processor.thumbnailData(from: try png(width: 400, height: 200)))
    let source = try #require(CGImageSourceCreateWithData(out as CFData, nil))
    #expect((CGImageSourceGetType(source) as String?) == UTType.jpeg.identifier)
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(max(decoded.width, decoded.height) == 64)
    #expect(processor.thumbnailData(from: Data("<html>".utf8)) == nil)
    #expect(processor.thumbnailData(from: try png(width: 2000, height: 1000)) == nil)  // over the pixel cap
  }

  /// r3 B6 / O6: only allowlisted formats are decoded (TIFF and BMP are refused even though ImageIO
  /// reads them), and the default cap is about 16 MP.
  @Test func theImageIOProcessorDecodesOnlyAllowlistedFormats() throws {
    func encoded(_ type: UTType, width: Int = 32, height: Int = 32) throws -> Data {
      let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      let image = try #require(context.makeImage())
      let data = NSMutableData()
      let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
      CGImageDestinationAddImage(destination, image, nil)
      #expect(CGImageDestinationFinalize(destination))
      return data as Data
    }
    let processor = ImageIOThumbnailProcessor()
    #expect(ImageIOThumbnailProcessor.defaultMaxSourcePixels == 16_000_000)
    for allowed in [UTType.jpeg, .png, .gif] {
      #expect(processor.thumbnailData(from: try encoded(allowed)) != nil, "\(allowed)")
    }
    for refused in [UTType.tiff, .bmp] {
      #expect(processor.thumbnailData(from: try encoded(refused)) == nil, "\(refused)")
    }
  }
  #endif
}
