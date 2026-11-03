import Foundation
import TodayComposer
@testable import WidgetBridge

/// Library port fake: fixed settings and library, or a thrown error. Records each `now` asked for.
struct FakeTodayLibrary: TodayLibraryProviding {
  var feeds: [TodayFeed] = []
  var folders: [TodayFolder] = []
  var items: [TodayItem] = []
  var settings = TodaySettings()
  var failure: (any Error)? = nil
  /// The `now` of every read, in order.
  let reads = DateLog()

  func todayInputs(now: Date) async throws -> TodayInputs {
    if let failure { throw failure }
    reads.append(now)
    return TodayInputs(settings: settings, library: TodayLibrarySnapshot(feeds: feeds, folders: folders, items: items))
  }
}

/// A library whose items can change between reads (a later refresh writing new rows).
final class MutableTodayLibrary: TodayLibraryProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var items: [TodayItem]
  init(_ items: [TodayItem]) { self.items = items }
  func set(_ items: [TodayItem]) { lock.withLock { self.items = items } }
  func todayInputs(now: Date) async throws -> TodayInputs {
    TodayInputs(library: TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: lock.withLock { items }))
  }
}

/// WidgetCenter spy: records every reload request, in order.
final class SpyTimelineReloader: WidgetTimelineReloading, @unchecked Sendable {
  private let lock = NSLock()
  private var kinds: [String] = []
  var reloadedKinds: [String] { lock.withLock { kinds } }
  func reloadTimelines(ofKind kind: String) { lock.withLock { kinds.append(kind) } }
}

final class DateLog: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [Date] = []
  var all: [Date] { lock.withLock { values } }
  func append(_ date: Date) { lock.withLock { values.append(date) } }
}

struct FakeFailure: Error {}

/// A store whose writes always fail; reads return what it was seeded with.
struct FailingSnapshotStore: WidgetSnapshotStoring {
  var seeded: TodayWidgetSnapshot? = nil
  func read() throws -> TodayWidgetSnapshot? { seeded }
  func write(_ snapshot: TodayWidgetSnapshot) throws { throw FakeFailure() }
}

/// A library whose listed reads (1-based) are held after reading until released. It returns the
/// items present when the read arrived, like a real read that then takes a while.
actor GatedTodayLibrary: TodayLibraryProviding {
  private var items: [TodayItem] = []
  private var gates: [Int: CheckedContinuation<Void, Never>] = [:]
  private let held: Set<Int>
  private(set) var calls = 0
  private(set) var arrivedAtGate = 0

  init(hold: Set<Int>) { held = hold }

  func set(_ items: [TodayItem]) { self.items = items }

  func todayInputs(now: Date) async throws -> TodayInputs {
    calls += 1
    let call = calls
    let inputs = TodayInputs(library: TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: items))
    if held.contains(call) {
      arrivedAtGate += 1
      await withCheckedContinuation { gates[call] = $0 }
    }
    return inputs
  }

  func release(_ call: Int) { gates.removeValue(forKey: call)?.resume() }
}

extension TodayWidgetSnapshot {
  /// Item ids in widget order: hero first, then cards.
  var itemIDs: [String] { [hero?.itemID].compactMap { $0 } + cards.map(\.itemID) }
}

/// Polls until `condition` holds (bounded) so tests don't depend on scheduling luck.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
  for _ in 0..<2000 {
    if await condition() { return true }
    await Task.yield()
    try? await Task.sleep(nanoseconds: 1_000_000)
  }
  return false
}

/// A clock tests move forward.
final class SteppingClock: TodayClock, @unchecked Sendable {
  private let lock = NSLock()
  private var value: Date
  init(_ start: Date) { value = start }
  var now: Date { lock.withLock { value } }
  func advance(by seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
}

/// A store whose reads always fail (e.g. a corrupt file) and whose writes succeed.
struct UnreadableSnapshotStore: WidgetSnapshotStoring {
  func read() throws -> TodayWidgetSnapshot? { throw FakeFailure() }
  func write(_ snapshot: TodayWidgetSnapshot) throws {}
}

/// A JPEG-looking body (starts with the JPEG magic bytes) for `url`.
func jpegBody(_ url: URL) -> Data { Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(url.absoluteString.utf8) }

/// Thumbnail download fake (PQ2, r2 B3): answers each URL with `body` (nil = the download fails),
/// records every request and the most downloads it saw in flight at once.
final class FakeThumbnailFetcher: ThumbnailFetching, @unchecked Sendable {
  private let lock = NSLock()
  private var requested: [String] = []
  private var inFlight = 0
  private var peak = 0
  private let body: @Sendable (URL) -> ThumbnailResponse?
  private let delay: UInt64

  init(
    delayNanoseconds: UInt64 = 0,
    body: @escaping @Sendable (URL) -> ThumbnailResponse? = { ThumbnailResponse(data: jpegBody($0), contentType: "image/jpeg") }
  ) {
    self.body = body
    delay = delayNanoseconds
  }

  var requests: [String] { lock.withLock { requested } }
  var peakConcurrency: Int { lock.withLock { peak } }

  func fetch(_ url: URL) async throws -> ThumbnailResponse {
    lock.withLock {
      requested.append(url.absoluteString)
      inFlight += 1
      peak = max(peak, inFlight)
    }
    if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
    lock.withLock { inFlight -= 1 }
    guard let response = body(url) else { throw FakeFailure() }
    return response
  }
}

func temporaryDirectory(_ name: String) -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
}

extension TodayWidgetBridge {
  /// `refreshDidWrite()` waits only for the text write (r4 B10); tests that check thumbnails wait
  /// for the bridge to be idle.
  func refreshAndSettle() async {
    await refreshDidWrite()
    await waitUntilIdle()
  }
}

/// A thumbnail fetcher that holds every download until released (r3 X1-X3, PQ5).
actor HeldThumbnailFetcher: ThumbnailFetching {
  private var held: [CheckedContinuation<Void, Never>] = []
  private var isReleased = false
  private(set) var requests: [String] = []
  private let body: @Sendable (URL) -> ThumbnailResponse?

  init(body: @escaping @Sendable (URL) -> ThumbnailResponse? = { ThumbnailResponse(data: jpegBody($0), contentType: "image/jpeg") }) {
    self.body = body
  }

  var waiting: Int { held.count }

  func release() {
    isReleased = true
    for continuation in held { continuation.resume() }
    held = []
  }

  func fetch(_ url: URL) async throws -> ThumbnailResponse {
    requests.append(url.absoluteString)
    if !isReleased { await withCheckedContinuation { held.append($0) } }
    guard let response = body(url) else { throw FakeFailure() }
    return response
  }
}

/// Keeps every written snapshot, in order; writes fail while `failsWrites` is set.
final class RecordingSnapshotStore: WidgetSnapshotStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var written: [TodayWidgetSnapshot] = []
  private var failing = false

  var history: [TodayWidgetSnapshot] { lock.withLock { written } }
  func setFailsWrites(_ fails: Bool) { lock.withLock { failing = fails } }

  func read() throws -> TodayWidgetSnapshot? { lock.withLock { written.last } }
  func write(_ snapshot: TodayWidgetSnapshot) throws {
    try lock.withLock {
      if failing { throw FakeFailure() }
      written.append(snapshot)
    }
  }
}

/// Thumbnails that are always stored but whose prune always fails (r3 R07).
struct PruneFailingThumbnailStore: ThumbnailStoring {
  func thumbnail(for url: URL) async -> String? { fileName(for: url) }
  func storedThumbnail(for url: URL) -> String? { fileName(for: url) }
  func fileName(for url: URL) -> String { FileThumbnailStore.fileName(for: url) }
  func prune(keeping names: Set<String>) throws { throw FakeFailure() }
}
