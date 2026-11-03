import Foundation
import SwiftData
import Testing
@testable import SyncStore

// AUR-55 PQ4 / r2 B4: the app's read / hide / mark-all-read actions go through one mutation
// service that saves, then tells the library-change observer (the widget bridge). The model
// methods (`ItemState.markRead`, `Feed.advanceMarkAllRead`, ...) stay free of side effects.

/// Records each notification together with what a fresh context saw at that moment, so a test can
/// tell "notified after the save" from "notified before".
@MainActor
final class RecordingLibraryObserver: LibraryChangeObserving {
  private let container: ModelContainer
  private(set) var notifications = 0
  private(set) var savedReadIDs: [Set<String>] = []

  init(container: ModelContainer) { self.container = container }

  func libraryDidChange() async {
    notifications += 1
    let states = (try? ModelContext(container).fetch(FetchDescriptor<ItemState>())) ?? []
    savedReadIDs.append(Set(states.filter(\.isRead).map(\.itemID)))
  }
}

@MainActor
struct LibraryMutationsTests {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
  private let feedURL = "https://a.example/feed"

  private func setUp() throws -> (ModelContainer, RecordingLibraryObserver, LibraryMutations) {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let feed = Feed(normalizedURL: feedURL)
    container.mainContext.insert(feed)
    container.mainContext.insert(Item(id: "a", published: t0, firstSeenAt: t0, feed: feed))
    container.mainContext.insert(Item(id: "b", published: t0, firstSeenAt: t0, feed: feed))
    container.mainContext.insert(ItemState(itemID: "b", isStarred: true, starredChangedAt: t0))
    try container.mainContext.save()
    let observer = RecordingLibraryObserver(container: container)
    return (container, observer, LibraryMutations(context: container.mainContext, libraryChanges: observer))
  }

  private func states(_ container: ModelContainer) throws -> [String: ItemState] {
    Dictionary(uniqueKeysWithValues: try ModelContext(container).fetch(FetchDescriptor<ItemState>()).map { ($0.itemID, $0) })
  }

  @Test func setReadSavesThenNotifies() async throws {
    let (container, observer, mutations) = try setUp()

    try await mutations.setRead(true, itemID: "a", at: t0)
    try await mutations.setRead(true, itemID: "b", at: t0.addingTimeInterval(1))

    let saved = try states(container)
    #expect(saved.count == 2)  // created for "a", updated for "b"
    #expect(saved["a"]?.isRead == true && saved["a"]?.readChangedAt == t0)
    #expect(saved["b"]?.isRead == true && saved["b"]?.isStarred == true)
    #expect(observer.notifications == 2)
    #expect(observer.savedReadIDs == [["a"], ["a", "b"]])  // each notification saw its own save

    try await mutations.setRead(false, itemID: "a", at: t0.addingTimeInterval(2))
    #expect(try states(container)["a"]?.isRead == false)
    #expect(observer.notifications == 3)
  }

  @Test func setHiddenSavesThenNotifies() async throws {
    let (container, observer, mutations) = try setUp()
    try await mutations.setHidden(true, itemID: "a", at: t0)
    let state = try #require(try states(container)["a"])
    #expect(state.isHidden && state.hiddenChangedAt == t0)
    #expect(observer.notifications == 1)
  }

  @Test func markAllReadGlobalAndPerFeedSaveTheWatermarkThenNotify() async throws {
    let (container, observer, mutations) = try setUp()
    try await mutations.markAllRead(at: t0.addingTimeInterval(5))
    #expect(try SyncStoreSchema.settings(in: ModelContext(container)).globalMarkAllReadBefore == ReadState.quantized(t0.addingTimeInterval(5)))
    try await mutations.markAllRead(feedID: feedURL, at: t0.addingTimeInterval(9))
    let feed = try #require(try ModelContext(container).fetch(FetchDescriptor<Feed>()).first)
    #expect(feed.markAllReadBefore == ReadState.quantized(t0.addingTimeInterval(9)))
    #expect(observer.notifications == 2)
  }

  /// Nothing saved, nothing notified: an unknown feed throws before any change.
  @Test func anUnknownFeedThrowsWithoutNotifying() async throws {
    let (_, observer, mutations) = try setUp()
    await #expect(throws: LibraryMutationError.feedNotFound("https://nope.example")) {
      try await mutations.markAllRead(feedID: "https://nope.example", at: t0)
    }
    #expect(observer.notifications == 0)
  }

  /// The relay lets the app connect the widget bridge after the sync session was built.
  @Test func theRelayForwardsOnceConnected() async throws {
    let (container, observer, _) = try setUp()
    let relay = LibraryChangeRelay()
    relay.connect(observer)
    await relay.libraryDidChange()
    await relay.libraryDidChange()
    #expect(observer.notifications == 2)
    _ = container
  }

  /// r3 O7: a change before the bridge is connected isn't lost: the relay keeps one pending
  /// change (several collapse into one) and replays it when an observer connects.
  @Test func theRelayReplaysAChangeMadeBeforeConnecting() async throws {
    let (container, observer, _) = try setUp()
    let relay = LibraryChangeRelay()
    await relay.libraryDidChange()
    await relay.libraryDidChange()
    #expect(relay.hasPendingChange)

    relay.connect(observer)
    #expect(!relay.hasPendingChange)
    for _ in 0..<2000 where observer.notifications == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
    #expect(observer.notifications == 1)

    let later = RecordingLibraryObserver(container: container)
    relay.connect(later)  // nothing pending: no replay
    await relay.libraryDidChange()
    #expect(later.notifications == 1)
    #expect(observer.notifications == 1)
  }

  /// r4 O16: the pending change is replayed once: connecting again (another observer, or the
  /// same one) replays nothing.
  @Test func aSecondConnectDoesNotReplay() async throws {
    let (container, observer, _) = try setUp()
    let relay = LibraryChangeRelay()
    await relay.libraryDidChange()
    relay.connect(observer)
    for _ in 0..<2000 where observer.notifications == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
    #expect(observer.notifications == 1)

    let second = RecordingLibraryObserver(container: container)
    relay.connect(second)
    relay.connect(observer)
    try await Task.sleep(nanoseconds: 200_000_000)  // a replay is a Task: give one time to land
    #expect(second.notifications == 0)
    #expect(observer.notifications == 1)
  }
}

/// r2 B4: a sync round that applied remote read / hidden changes notifies the observer after its
/// save, so a read on another device updates this device's widget.
@MainActor
struct SyncEngineLibraryChangeTests {
  @Test func aSyncRoundThatAppliedRemoteChangesNotifiesAfterSaving() async throws {
    let cloud = FakeSyncTransport()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func device(_ id: String) throws -> ModelContainer {
      let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
      let feed = Feed(normalizedURL: "https://a.example/feed")
      container.mainContext.insert(feed)
      container.mainContext.insert(Item(id: "a", published: t0, firstSeenAt: t0, feed: feed))
      try container.mainContext.save()
      return container
    }
    let a = try device("A")
    let b = try device("B")
    let engineA = SyncEngine(context: a.mainContext, transport: cloud, deviceID: "A", now: { t0 })
    let observer = RecordingLibraryObserver(container: b)
    let engineB = SyncEngine(context: b.mainContext, transport: cloud, deviceID: "B", now: { t0 }, libraryChanges: observer)
    try await engineA.sync()
    try await engineB.sync()
    let baseline = observer.notifications  // the first round applies A's feed and settings

    try await LibraryMutations(context: a.mainContext, libraryChanges: LibraryChangeRelay()).setRead(true, itemID: "a", at: t0)
    try await engineA.sync()
    try await engineB.sync()

    #expect(observer.notifications == baseline + 1)
    #expect(observer.savedReadIDs.last == ["a"])  // notified after the save

    try await engineB.sync()  // nothing new: no notification
    #expect(observer.notifications == baseline + 1)
  }
}

/// Records, at each notification, how many pushes the cloud had seen and whether the engine still
/// counted itself as syncing (r3 B7).
@MainActor
final class TimingLibraryObserver: LibraryChangeObserving {
  private let cloud: FakeSyncTransport
  weak var engine: SyncEngine?
  private(set) var pushesAtNotification: [Int] = []
  private(set) var syncingAtNotification: [Bool] = []
  var notifications: Int { pushesAtNotification.count }

  init(cloud: FakeSyncTransport) { self.cloud = cloud }

  func libraryDidChange() async {
    pushesAtNotification.append(await cloud.pushedPayloads.count)
    syncingAtNotification.append(engine?.isSyncing ?? true)
  }
}

/// r3 B7: the library-change notification is sent once the whole round is done (after the folder
/// merge and the push, outside `isSyncing`), and a round whose only change is a folder merge
/// notifies too.
@MainActor
struct SyncEngineNotificationTimingTests {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func aFolderMergeOnlyRoundNotifiesAfterThePush() async throws {
    let cloud = FakeSyncTransport()
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    container.mainContext.insert(Folder(id: "folder-a", name: "News", sortOrder: 0))
    container.mainContext.insert(Folder(id: "folder-b", name: "news ", sortOrder: 1))
    try container.mainContext.save()
    let observer = TimingLibraryObserver(cloud: cloud)
    let engine = SyncEngine(context: container.mainContext, transport: cloud, deviceID: "A", now: { t0 }, libraryChanges: observer)
    observer.engine = engine

    let report = try await engine.sync()

    #expect(report.applied == 0)
    #expect(try container.mainContext.fetch(FetchDescriptor<Folder>()).map(\.id) == ["folder-a"])
    #expect(observer.notifications == 1)
    #expect(observer.pushesAtNotification.first.map { $0 > 0 } == true, "notified after the push")
    #expect(observer.syncingAtNotification == [false])

    _ = try await engine.sync()  // nothing changed: no notification
    #expect(observer.notifications == 1)
  }

  @Test func aRoundThatAppliedRemoteChangesNotifiesOutsideTheRound() async throws {
    let cloud = FakeSyncTransport()
    let a = try SyncStoreSchema.makeModelContainer(inMemory: true)
    a.mainContext.insert(Feed(normalizedURL: "https://a.example/feed"))
    try a.mainContext.save()
    try await SyncEngine(context: a.mainContext, transport: cloud, deviceID: "A", now: { t0 }).sync()

    let b = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let observer = TimingLibraryObserver(cloud: cloud)
    let engine = SyncEngine(context: b.mainContext, transport: cloud, deviceID: "B", now: { t0 }, libraryChanges: observer)
    observer.engine = engine
    let report = try await engine.sync()

    #expect(report.applied > 0)
    #expect(observer.syncingAtNotification == [false])
  }
}
