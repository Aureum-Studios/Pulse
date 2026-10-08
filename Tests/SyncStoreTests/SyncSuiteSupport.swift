import Foundation
import OPMLService
import SwiftData
import Testing
@testable import SyncStore
@testable import SyncStoreOPML

// AUR-27: shared fixtures for the primary SyncStore suite (SPEC "Testing Decisions → SyncStore seam").
//
// The suite reuses the AUR-22 fakes as-is: `FakeSyncTransport` is the cloud (one CloudKit private
// database), `SimulatedDevice` is one device's in-memory SwiftData store + `SyncEngine`, and
// `TestClock` is the injected clock. What this file adds:
// - `SyncWorld`: a cloud, a clock and several devices, each behind its own `DeviceLink`, so a single
//   device can go offline or hit transport faults while the others keep syncing.
// - `DeviceLink`: per-device network, fault injection and an in-flight-fetch hook in front of the
//   shared cloud.
// - Small device helpers (fetched items, explicit item state, OPML through `SyncStoreOPMLLibrary`).
//
// Suite files: MultiDeviceLibrarySyncTests, ItemStateAndWatermarkSyncTests, RetentionSyncTests,
// OPMLFixtureSyncTests (+ OPMLFixtures and Fixtures/OPML), SyncUnavailableNoDataLossTests.

/// A shared fake cloud, an injected clock, and any number of devices.
@MainActor
final class SyncWorld {
  let cloud = FakeSyncTransport()
  let clock = TestClock()
  private var links: [String: DeviceLink] = [:]

  /// A device whose engine talks to the cloud through its own ``DeviceLink``. Device IDs are unique:
  /// a second device with the same ID would share LWW tie-breaks and stamps with the first.
  func device(
    _ id: String, skew: TimeInterval = 0, sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> SimulatedDevice {
    try #require(links[id] == nil, "device \(id) already exists in this world", sourceLocation: sourceLocation)
    let link = DeviceLink(cloud: cloud)
    links[id] = link
    return try SimulatedDevice(id, cloud: link, clock: clock, skew: skew)
  }

  func devices(_ ids: String...) throws -> [SimulatedDevice] {
    try ids.map { try device($0) }
  }

  /// The link created for device `id`; records an issue and throws if there is no such device.
  func link(_ id: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> DeviceLink {
    try #require(links[id], "no device \(id) in this world", sourceLocation: sourceLocation)
  }

  /// Syncs every device in order, `rounds` times (two rounds let every device see every push).
  func syncAll(_ devices: [SimulatedDevice], rounds: Int = 2) async throws {
    for _ in 0..<rounds {
      for device in devices { try await device.sync() }
    }
  }

  /// Every device reports the same synced library (`SimulatedDevice.syncedLibrary()`, compared
  /// line-order-insensitively so same-named folders can't make it flaky); returns it.
  @discardableResult
  func expectConverged(
    _ devices: [SimulatedDevice], sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> String {
    let expected = try librarySummary(devices[0])
    for device in devices.dropFirst() {
      let actual = try librarySummary(device)
      #expect(actual == expected, "\n\(actual)\n--- differs from ---\n\(expected)", sourceLocation: sourceLocation)
    }
    return expected
  }

  /// The cloud's records of one kind in a stable order (the fake stores them in a dictionary).
  func cloudRecords(_ kind: SyncRecordKind) async throws -> [SyncRecord] {
    try await cloud.records(of: kind).sorted { $0.key.id < $1.key.id }
  }

  /// `SimulatedDevice.syncedLibrary()` with its lines sorted, so equal libraries compare equal.
  func librarySummary(_ device: SimulatedDevice) throws -> String {
    try device.syncedLibrary().split(separator: "\n").sorted().joined(separator: "\n")
  }
}

/// One device's connection to the shared cloud: its own network switch, one-shot fault injection, and
/// a hook that runs while a fetch is in flight. Everything that gets through is forwarded unchanged to
/// the ``FakeSyncTransport``.
actor DeviceLink: SyncTransport {
  enum Failure: Error, Equatable {
    case offline
    case injectedFetchFailure
    case injectedPushFailure
  }

  private let cloud: FakeSyncTransport
  private var isOnline = true
  private var fetchFailuresToInject = 0
  /// Next push stores only this many records, then throws (CloudKit's non-atomic partial batch).
  private var partialPushLimit: Int?
  private var inFlightFetchHook: (@MainActor @Sendable () throws -> Void)?

  init(cloud: FakeSyncTransport) {
    self.cloud = cloud
  }

  func setOnline(_ online: Bool) {
    isOnline = online
  }

  func failNextFetch() {
    fetchFailuresToInject += 1
  }

  /// The next push stores the first `count` records and then fails.
  func failNextPush(afterStoring count: Int = 0) {
    partialPushLimit = count
  }

  /// Runs `body` on the MainActor during the next successful fetch: after the cloud has answered and
  /// before the engine sees the changes. Simulates the user editing while a sync round is in flight.
  func duringNextFetch(_ body: @escaping @MainActor @Sendable () throws -> Void) {
    inFlightFetchHook = body
  }

  func push(_ records: [SyncRecord]) async throws {
    guard isOnline else { throw Failure.offline }
    if let limit = partialPushLimit {
      partialPushLimit = nil
      try await cloud.push(Array(records.prefix(limit)))
      throw Failure.injectedPushFailure
    }
    try await cloud.push(records)
  }

  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet {
    guard isOnline else { throw Failure.offline }
    if fetchFailuresToInject > 0 {
      fetchFailuresToInject -= 1
      throw Failure.injectedFetchFailure
    }
    let changes = try await cloud.fetchChanges(since: token)
    if let hook = inFlightFetchHook {
      inFlightFetchHook = nil
      try await hook()
    }
    return changes
  }
}

// MARK: - Device helpers

extension SimulatedDevice {
  /// Inserts an item as FeedFetching would after a refresh (full content, local arrival time).
  @discardableResult
  func insertFetchedItem(
    _ itemID: String,
    in feed: Feed,
    published: Date?,
    firstSeenAt: Date,
    content: String = "<p>full body</p>"
  ) throws -> Item {
    let item = Item(
      id: itemID,
      title: "Title \(itemID)",
      link: "https://example.com/\(itemID)",
      published: published,
      summary: "Summary \(itemID)",
      contentHTML: content,
      imageURL: "https://example.com/\(itemID).png",
      firstSeenAt: firstSeenAt,
      feed: feed
    )
    context.insert(item)
    try context.save()
    return item
  }

  /// The item's `ItemState`, inserted (all defaults) if it has none yet. Does not save.
  func editState(_ itemID: String) throws -> ItemState {
    if let existing = try itemState(itemID) { return existing }
    let state = ItemState(itemID: itemID)
    context.insert(state)
    return state
  }

  func unreadCount() throws -> Int {
    try UnreadQueries.unreadCount(in: context)
  }

  /// Unread count of the feed at `url`. A missing feed is a failure (recorded at the caller), never
  /// a vacuous 0.
  func unreadCount(feed url: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> Int {
    let feed = try #require(try feed(url), "no feed \(url)", sourceLocation: sourceLocation)
    return try UnreadQueries.unreadCount(in: feed, context: context)
  }

  func pendingChangeCount() throws -> Int {
    try engine.pendingChangeCount()
  }

  /// OPML import/export against this device's real SwiftData library.
  func opmlLibrary() -> SyncStoreOPMLLibrary {
    SyncStoreOPMLLibrary(context: context)
  }

  func opmlService() -> OPMLService {
    OPMLService(store: opmlLibrary())
  }

  /// Order-insensitive view of the library as OPML sees it (feeds, titles, folders, memberships).
  func opmlView() async throws -> OPMLLibraryView {
    OPMLLibraryView(try await opmlLibrary().librarySnapshot())
  }
}

/// Order-insensitive view of an `OPMLLibrarySnapshot`, for "equivalent library" assertions.
struct OPMLLibraryView: Equatable, CustomStringConvertible {
  struct FeedView: Hashable {
    let url: String
    let title: String?
    let customTitle: String?
    let siteURL: String?
    let folders: Set<String>
  }

  let feeds: Set<FeedView>
  let folders: [String]

  init(_ snapshot: OPMLLibrarySnapshot) {
    feeds = Set(
      snapshot.feeds.map {
        FeedView(
          url: $0.feed.normalizedURL,
          title: $0.feed.title,
          customTitle: $0.feed.customTitle,
          siteURL: $0.feed.siteURL,
          folders: Set($0.folders)
        )
      })
    folders = snapshot.folders.sorted()
  }

  /// Feed URL → folder names.
  var membership: [String: Set<String>] {
    Dictionary(uniqueKeysWithValues: feeds.map { ($0.url, $0.folders) })
  }

  var description: String {
    let lines = feeds.sorted { $0.url < $1.url }.map {
      "\($0.url) title=\($0.title ?? "nil") custom=\($0.customTitle ?? "nil") "
        + "site=\($0.siteURL ?? "nil") folders=\($0.folders.sorted())"
    }
    return (lines + ["folders: \(folders)"]).joined(separator: "\n")
  }
}
