import Foundation
import TodayComposer
import WidgetBridge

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
