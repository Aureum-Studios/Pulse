import Foundation
import SwiftData
import SyncAvailability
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
    return (container, observer, LibraryMutations(context: container.mainContext, libraryChanges: observer, localChanges: NoLocalChangesSync()))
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

    try await LibraryMutations(context: a.mainContext, libraryChanges: LibraryChangeRelay(), localChanges: NoLocalChangesSync())
      .setRead(true, itemID: "a", at: t0)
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

// MARK: - AUR-84: every saved change also tells sync

/// One ordered log for the widget-side and sync-side doubles. Each entry carries what a fresh
/// context saw as read at that moment, so a test can tell "after the save" from "before".
@MainActor
final class LibraryNotificationLog {
  enum Event: Equatable {
    case libraryDidChange(savedReadIDs: Set<String>)
    case localChangesDidOccur(savedReadIDs: Set<String>)
  }

  private let container: ModelContainer
  private(set) var events: [Event] = []

  init(container: ModelContainer) { self.container = container }

  var savedReadIDs: Set<String> {
    let states = (try? ModelContext(container).fetch(FetchDescriptor<ItemState>())) ?? []
    return Set(states.filter(\.isRead).map(\.itemID))
  }

  func record(_ event: (Set<String>) -> Event) { events.append(event(savedReadIDs)) }
}

@MainActor
final class LoggingLibraryObserver: LibraryChangeObserving {
  private let log: LibraryNotificationLog
  init(_ log: LibraryNotificationLog) { self.log = log }
  func libraryDidChange() async { log.record { .libraryDidChange(savedReadIDs: $0) } }
}

@MainActor
final class LoggingLocalChangesSync: LocalChangesSyncing {
  private let log: LibraryNotificationLog
  init(_ log: LibraryNotificationLog) { self.log = log }
  func localChangesDidOccur() { log.record { .localChangesDidOccur(savedReadIDs: $0) } }
}

/// AUR-84: LibraryMutations tells sync about each saved change (so it is pushed without waiting for
/// the next scheduled round), after telling the widget; a change that changes nothing tells nobody.
@MainActor
struct LibraryMutationsSyncTests {
  private let feedURL = "https://a.example/feed"
  private let clock = TestClock()
  private let accounts = FakeICloudAccounts()

  /// Real chain: LibraryMutations → SyncControllerLocalChanges → SyncAvailabilityController →
  /// SyncEngine → (fake) iCloud.
  private func syncedDevice(_ id: String) async throws -> (AvailabilityDevice, LibraryMutations) {
    let device = try AvailabilityDevice(id, accounts: accounts, account: .available(accountID: "A"), clock: clock)
    let feed = Feed(normalizedURL: feedURL)
    device.context.insert(feed)
    device.context.insert(Item(id: "a", published: clock.now, firstSeenAt: clock.now, feed: feed))
    try device.context.save()
    await device.controller.start()
    let mutations = LibraryMutations(
      context: device.context, libraryChanges: NoLibraryChangeObserver(),
      localChanges: SyncControllerLocalChanges(device.controller))
    return (device, mutations)
  }

  private var cloud: FakeSyncTransport { get async { await accounts.database(for: "A") } }

  /// Polls (the hook only schedules the sync); a hang guard, not a latency assertion.
  private func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<10_000 {
      if try await condition() { return true }
      try await Task.sleep(nanoseconds: 1_000_000)
    }
    return try await condition()
  }

  private func cloudItemStateIDs() async throws -> Set<String> {
    Set(try await cloud.records(of: .itemState).map(\.key.id))
  }

  /// Tracer: a read reaches iCloud and another device without anyone calling sync.
  @Test func aReadIsPushedWithoutAnExplicitSync() async throws {
    let (_, mutations) = try await syncedDevice("phone")
    #expect(try await cloudItemStateIDs().isEmpty)

    try await mutations.setRead(true, itemID: "a", at: clock.now)

    #expect(try await eventually { try await cloudItemStateIDs().contains("a") })
    let mac = try AvailabilityDevice("mac", accounts: accounts, account: .available(accountID: "A"), clock: clock)
    await mac.controller.start()
    let state = try mac.context.fetch(FetchDescriptor<ItemState>()).first { $0.itemID == "a" }
    #expect(state?.isRead == true)
  }

  @Test func hideAndMarkAllReadArePushedToo() async throws {
    let (_, mutations) = try await syncedDevice("phone")

    try await mutations.setHidden(true, itemID: "a", at: clock.now)
    #expect(try await eventually { try await cloudItemStateIDs().contains("a") })

    clock.advance()
    let beforeGlobal = await cloud.pushedPayloads.count
    try await mutations.markAllRead(at: clock.now)
    #expect(try await eventually { await cloud.pushedPayloads.count > beforeGlobal })
    #expect(!(try await cloud.records(of: .settings)).isEmpty)

    clock.advance()
    let pushesBefore = await cloud.pushedPayloads.count
    try await mutations.markAllRead(feedID: feedURL, at: clock.now)
    #expect(try await eventually { await cloud.pushedPayloads.count > pushesBefore })
    #expect(try await cloud.records(of: .feed).count == 1)
  }

  /// A change that changes nothing is not pushed, even when a round runs right after it.
  @Test func aNoOpMutationPushesNothing() async throws {
    let (device, mutations) = try await syncedDevice("phone")
    try await mutations.setRead(true, itemID: "a", at: clock.now)
    try await mutations.setHidden(true, itemID: "a", at: clock.now)
    try await mutations.markAllRead(at: clock.now)
    try await mutations.markAllRead(feedID: feedURL, at: clock.now)
    #expect(try await eventually { device.controller.pendingChangeCount == 0 && (try? device.engine.pendingChangeCount()) == 0 })
    await device.controller.syncNow()
    let settled = await cloud.pushedPayloads.count

    clock.advance()
    try await mutations.setRead(true, itemID: "a", at: clock.now)  // already read
    try await mutations.setHidden(true, itemID: "a", at: clock.now)  // already hidden
    try await mutations.setRead(false, itemID: "never-seen", at: clock.now)  // unread by default
    try await mutations.markAllRead(at: clock.now.addingTimeInterval(-120))  // older than the watermark
    try await mutations.markAllRead(feedID: feedURL, at: clock.now.addingTimeInterval(-120))
    await device.controller.syncNow()

    #expect(await cloud.pushedPayloads.count == settled)
    #expect(try device.context.fetch(FetchDescriptor<ItemState>()).map(\.itemID) == ["a"])
  }

  // MARK: Notification contract (recording doubles)

  private func logged() throws -> (ModelContainer, LibraryNotificationLog, LibraryMutations) {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let feed = Feed(normalizedURL: feedURL)
    container.mainContext.insert(feed)
    container.mainContext.insert(Item(id: "a", published: clock.now, firstSeenAt: clock.now, feed: feed))
    try container.mainContext.save()
    let log = LibraryNotificationLog(container: container)
    let mutations = LibraryMutations(
      context: container.mainContext, libraryChanges: LoggingLibraryObserver(log), localChanges: LoggingLocalChangesSync(log))
    return (container, log, mutations)
  }

  /// The defined order: save, then the widget (libraryDidChange), then sync
  /// (localChangesDidOccur), once each per change.
  @Test func eachChangeSavesThenTellsTheWidgetThenSync() async throws {
    let (_, log, mutations) = try logged()

    try await mutations.setRead(true, itemID: "a", at: clock.now)
    try await mutations.setHidden(true, itemID: "b", at: clock.now)
    try await mutations.markAllRead(at: clock.now)
    try await mutations.markAllRead(feedID: feedURL, at: clock.now)

    let afterEachSave: Set<String> = ["a"]
    #expect(log.events == Array(repeating: [
      .libraryDidChange(savedReadIDs: afterEachSave), .localChangesDidOccur(savedReadIDs: afterEachSave),
    ], count: 4).flatMap { $0 })
  }

  @Test func aNoOpTellsNobody() async throws {
    let (_, log, mutations) = try logged()
    try await mutations.setRead(true, itemID: "a", at: clock.now)
    try await mutations.markAllRead(at: clock.now)
    try await mutations.markAllRead(feedID: feedURL, at: clock.now)
    let before = log.events

    try await mutations.setRead(true, itemID: "a", at: clock.now.addingTimeInterval(1))
    try await mutations.setHidden(false, itemID: "a", at: clock.now)
    try await mutations.setRead(false, itemID: "b", at: clock.now)
    try await mutations.markAllRead(at: clock.now.addingTimeInterval(-1))
    try await mutations.markAllRead(feedID: feedURL, at: clock.now)

    #expect(log.events == before)
  }

  @Test func anUnknownFeedTellsNobody() async throws {
    let (_, log, mutations) = try logged()
    await #expect(throws: LibraryMutationError.feedNotFound("https://nope.example")) {
      try await mutations.markAllRead(feedID: "https://nope.example", at: clock.now)
    }
    #expect(log.events.isEmpty)
  }
}
