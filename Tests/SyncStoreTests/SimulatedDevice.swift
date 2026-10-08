import Foundation
import SwiftData
import os
@testable import SyncStore

/// Manually advanced clock shared by simulated devices (optionally skewed per device).
final class TestClock: Sendable {
  private let current: OSAllocatedUnfairLock<Date>

  init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
    current = OSAllocatedUnfairLock(initialState: start)
  }

  var now: Date { current.withLock { $0 } }

  func advance(seconds: TimeInterval = 60) {
    current.withLock { $0 += seconds }
  }
}

/// One device: its own in-memory SwiftData store and sync engine, talking to the shared fake cloud.
@MainActor
final class SimulatedDevice {
  let container: ModelContainer
  let context: ModelContext
  let engine: SyncEngine

  init(_ deviceID: String, cloud: FakeSyncTransport, clock: TestClock, skew: TimeInterval = 0) throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
    engine = SyncEngine(
      context: context,
      transport: cloud,
      deviceID: deviceID,
      now: { clock.now.addingTimeInterval(skew) }
    )
  }

  @discardableResult
  func sync() async throws -> SyncEngine.Report {
    try await engine.sync()
  }

  // MARK: - Library edits

  @discardableResult
  func subscribe(_ url: String, title: String? = nil) throws -> Feed {
    let feed = Feed(normalizedURL: url, title: title)
    context.insert(feed)
    try context.save()
    return feed
  }

  @discardableResult
  func makeFolder(_ name: String, sortOrder: Int = 0) throws -> Folder {
    let folder = Folder(name: name, sortOrder: sortOrder)
    context.insert(folder)
    try context.save()
    return folder
  }

  // MARK: - Queries

  func feeds() throws -> [Feed] {
    try context.fetch(FetchDescriptor<Feed>(sortBy: [SortDescriptor(\.normalizedURL)]))
  }

  func feed(_ url: String) throws -> Feed? {
    try feeds().first { $0.normalizedURL == url }
  }

  func folders() throws -> [Folder] {
    try context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.name)]))
  }

  func folder(id: String) throws -> Folder? {
    try folders().first { $0.id == id }
  }

  func itemState(_ itemID: String) throws -> ItemState? {
    try context.fetch(FetchDescriptor<ItemState>()).first { $0.itemID == itemID }
  }

  func item(_ itemID: String) throws -> Item? {
    try context.fetch(FetchDescriptor<Item>()).first { $0.id == itemID }
  }

  func settings() throws -> Settings? {
    try context.fetch(FetchDescriptor<Settings>()).first
  }

  /// Comparable summary of everything that syncs, for convergence checks.
  func syncedLibrary() throws -> String {
    var lines: [String] = []
    for feed in try feeds() {
      let folderNames = feed.folders.map(\.name).sorted().joined(separator: ",")
      lines.append(
        "feed \(feed.normalizedURL) title=\(feed.title ?? "-") custom=\(feed.customTitle ?? "-") folders=[\(folderNames)]"
      )
    }
    for folder in try folders() {
      lines.append("folder \(folder.id) \(folder.name) #\(folder.sortOrder)")
    }
    let states = try context.fetch(FetchDescriptor<ItemState>(sortBy: [SortDescriptor(\.itemID)]))
    for state in states {
      lines.append(
        "state \(state.itemID) r=\(state.isRead) s=\(state.isStarred) l=\(state.isSavedForLater) h=\(state.isHidden)"
      )
    }
    if let settings = try settings() {
      lines.append(
        "settings \(settings.refreshIntervalSeconds) \(settings.textSize) \(settings.showUnreadBadge) \(settings.todaySectioningMode)"
      )
    }
    return lines.joined(separator: "\n")
  }
}
