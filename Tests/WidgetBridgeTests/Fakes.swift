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
