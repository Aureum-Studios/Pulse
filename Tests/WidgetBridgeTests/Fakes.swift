import Foundation
import TodayComposer
import WidgetBridge

/// Library port fake: a fixed snapshot and settings, or a thrown error.
struct FakeTodayLibrary: TodayLibraryProviding {
  var feeds: [TodayFeed] = []
  var folders: [TodayFolder] = []
  var items: [TodayItem] = []
  var settings = TodaySettings()
  var failure: (any Error)? = nil
  /// The cutoffs the bridge asked for, in order.
  let cutoffs = CutoffLog()

  func todaySettings() async throws -> TodaySettings {
    if let failure { throw failure }
    return settings
  }

  func todayLibrary(itemsSeenSince cutoff: Date) async throws -> TodayLibrarySnapshot {
    if let failure { throw failure }
    cutoffs.append(cutoff)
    return TodayLibrarySnapshot(feeds: feeds, folders: folders, items: items)
  }
}

/// WidgetCenter spy: records every reload request, in order.
final class SpyTimelineReloader: WidgetTimelineReloading, @unchecked Sendable {
  private let lock = NSLock()
  private var kinds: [String] = []
  var reloadedKinds: [String] { lock.withLock { kinds } }
  func reloadTimelines(ofKind kind: String) { lock.withLock { kinds.append(kind) } }
}

final class CutoffLog: @unchecked Sendable {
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

/// A library whose listed `todayLibrary` calls (1-based) are held after reading until released.
/// It returns the items present when the call arrived, like a real read that then takes a while.
actor GatedTodayLibrary: TodayLibraryProviding {
  private var items: [TodayItem] = []
  private var gates: [Int: CheckedContinuation<Void, Never>] = [:]
  private let held: Set<Int>
  private(set) var calls = 0
  private(set) var arrivedAtGate = 0

  init(hold: Set<Int>) { held = hold }

  func set(_ items: [TodayItem]) { self.items = items }

  nonisolated func todaySettings() async throws -> TodaySettings { TodaySettings() }

  func todayLibrary(itemsSeenSince cutoff: Date) async throws -> TodayLibrarySnapshot {
    calls += 1
    let call = calls
    let snapshot = TodayLibrarySnapshot(feeds: [TodayFeed(id: "f1")], items: items)
    if held.contains(call) {
      arrivedAtGate += 1
      await withCheckedContinuation { gates[call] = $0 }
    }
    return snapshot
  }

  func release(_ call: Int) { gates.removeValue(forKey: call)?.resume() }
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
