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

  func todaySettings() async throws -> TodaySettings {
    if let failure { throw failure }
    return settings
  }

  func todayLibrary(itemsSeenSince cutoff: Date) async throws -> TodayLibrarySnapshot {
    if let failure { throw failure }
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
