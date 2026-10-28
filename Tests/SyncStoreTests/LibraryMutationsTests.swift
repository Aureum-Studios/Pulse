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
    await relay.libraryDidChange()  // nothing connected: a no-op
    relay.connect(observer)
    await relay.libraryDidChange()
    #expect(observer.notifications == 1)
    _ = container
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
