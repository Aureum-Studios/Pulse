import FeedFetching
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import SyncStoreToday
import Testing
import TodayComposer
@testable import WidgetBridge
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-55 PQ4 / r2 B4 end to end: marking read, hiding and
// mark-all-read (through `LibraryMutations`) and remote changes applied by sync update the Today
// widget right away, through the same serialised, coalescing bridge the refresh uses.

private final class Reloads: WidgetTimelineReloading, @unchecked Sendable {
  private let lock = NSLock()
  private var kinds: [String] = []
  var count: Int { lock.withLock { kinds.count } }
  func reloadTimelines(ofKind kind: String) { lock.withLock { kinds.append(kind) } }
}

private extension TodayWidgetSnapshot {
  var ids: [String] { [hero?.itemID].compactMap { $0 } + cards.map(\.itemID) }
}

/// Counts Today reads (one per compose) and can hold the first one after it has read.
private actor CountingLibrary: TodayLibraryProviding {
  private let base: SyncStoreTodayLibrary
  private let holdFirst: Bool
  private var gate: CheckedContinuation<Void, Never>?
  private(set) var composes = 0
  private(set) var firstIsHeld = false

  init(container: ModelContainer, holdFirst: Bool = false) {
    base = SyncStoreTodayLibrary(modelContainer: container)
    self.holdFirst = holdFirst
  }

  func todayInputs(now: Date) async throws -> TodayInputs {
    composes += 1
    let inputs = try await base.todayInputs(now: now)
    if holdFirst && composes == 1 {
      firstIsHeld = true
      await withCheckedContinuation { gate = $0 }
    }
    return inputs
  }

  func release() { gate?.resume(); gate = nil }
}

private struct FailingStore: WidgetSnapshotStoring {
  func read() throws -> TodayWidgetSnapshot? { nil }
  func write(_ snapshot: TodayWidgetSnapshot) throws { throw URLError(.cannotWriteToFile) }
}

/// A shared cloud for two devices: keeps every pushed record, returns all of them on fetch
/// (merging is idempotent, so re-delivery is harmless).
private actor TinyCloud: SyncTransport {
  private var records: [SyncRecord] = []
  func push(_ pushed: [SyncRecord]) async throws { records += pushed }
  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet {
    SyncChangeSet(records: records, token: SyncChangeToken(data: Data("\(records.count)".utf8)))
  }
}

private func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
  for _ in 0..<2000 {
    if await condition() { return true }
    try? await Task.sleep(nanoseconds: 1_000_000)
  }
  return false
}

/// Counts AUR-84 "tell sync" calls.
@MainActor
private final class CountingLocalChangesSync: LocalChangesSyncing {
  private(set) var count = 0
  func localChangesDidOccur() { count += 1 }
}

@MainActor
struct LibraryChangeWidgetTests {
  private struct World {
    let container: ModelContainer
    let store = InMemoryWidgetSnapshotStore()
    let reloads = Reloads()
    let library: CountingLibrary
    let bridge: TodayWidgetBridge
    let mutations: LibraryMutations
    let sync = CountingLocalChangesSync()

    /// `items` newest first, all in `feedID`, first seen at t0 - their index in minutes.
    @MainActor
    init(items: [String], container: ModelContainer? = nil, store: (any WidgetSnapshotStoring)? = nil, holdFirst: Bool = false) throws {
      let container = try container ?? makeContainer()
      let context = container.mainContext
      let feed = try #require(try context.fetch(FetchDescriptor<Feed>()).first)
      for (index, id) in items.enumerated() {
        let date = t0.addingTimeInterval(-Double(index + 1) * 60)
        context.insert(Item(id: id, title: id, published: date, firstSeenAt: date, feed: feed))
      }
      try context.save()
      self.container = container
      library = CountingLibrary(container: container, holdFirst: holdFirst)
      bridge = TodayWidgetBridge(
        library: library, store: store ?? self.store, reloader: reloads, clock: FixedTodayClock(t0))
      mutations = LibraryMutations(context: context, libraryChanges: bridge, localChanges: sync)
    }

    /// r3 B5: mutations schedule the widget update; this waits for it (and its thumbnails).
    func snapshot() async throws -> TodayWidgetSnapshot {
      await bridge.waitUntilIdle()
      return try #require(try store.read())
    }

    func settle() async { await bridge.waitUntilIdle() }
  }

  /// 1. Marking the hero read drops it, promotes the next card, and reloads once.
  @Test func markingTheHeroReadPromotesTheNextCard() async throws {
    let world = try World(items: ["a", "b", "c"])
    _ = try await world.bridge.update()
    #expect(try await world.snapshot().hero?.itemID == "a")

    try await world.mutations.setRead(true, itemID: "a", at: t0)

    let snapshot = try await world.snapshot()
    #expect(snapshot.hero?.itemID == "b")
    #expect(snapshot.cards.map(\.itemID) == ["c"])
    #expect(world.reloads.count == 2)
  }

  /// 2. Hiding a card drops it from `cards` and reloads.
  @Test func hidingACardDropsItAndReloads() async throws {
    let world = try World(items: ["a", "b", "c"])
    _ = try await world.bridge.update()

    try await world.mutations.setHidden(true, itemID: "b", at: t0)

    #expect(try await world.snapshot().ids == ["a", "c"])
    #expect(world.reloads.count == 2)
  }

  /// 3. Mark-all-read, global and per feed, leaves "all caught up" and reloads.
  @Test(arguments: [false, true])
  func markAllReadShowsAllCaughtUp(perFeed: Bool) async throws {
    let world = try World(items: ["a", "b"])
    _ = try await world.bridge.update()

    if perFeed {
      try await world.mutations.markAllRead(feedID: feedID, at: t0.addingTimeInterval(1))
    } else {
      try await world.mutations.markAllRead(at: t0.addingTimeInterval(1))
    }

    let snapshot = try await world.snapshot()
    #expect(snapshot.ids.isEmpty)
    #expect(snapshot.emptyState == .allCaughtUp)
    #expect(world.reloads.count == 2)
  }

  /// 4. A read made on another device, applied here by sync, updates this device's widget.
  @Test func aRemoteReadAppliedBySyncUpdatesTheSnapshot() async throws {
    let cloud = TinyCloud()
    let other = try World(items: ["a", "b"])
    let here = try World(items: ["a", "b"])
    let otherEngine = SyncEngine(context: other.container.mainContext, transport: cloud, deviceID: "other", now: { t0 })
    let hereEngine = SyncEngine(
      context: here.container.mainContext, transport: cloud, deviceID: "here", now: { t0 }, libraryChanges: here.bridge)
    try await otherEngine.sync()
    try await hereEngine.sync()
    _ = try await here.bridge.update()
    #expect(try await here.snapshot().ids == ["a", "b"])

    try await other.mutations.setRead(true, itemID: "a", at: t0)
    try await otherEngine.sync()
    try await hereEngine.sync()

    #expect(try await here.snapshot().ids == ["b"])
  }

  /// 5. A burst of 50 marks costs at most 2 composes, and the last snapshot has every mark.
  @Test func aBurstOf50MarksLosesNoUpdate() async throws {
    let ids = (0..<50).map { String(format: "i%02d", $0) }
    let world = try World(items: ids, holdFirst: true)
    let mutations = world.mutations
    let library = world.library
    let bridge = world.bridge

    let first = Task { try await mutations.setRead(true, itemID: ids[0], at: t0) }
    #expect(await eventually { await library.firstIsHeld })  // compose 1 read, then held
    var rest: [Task<Void, any Error>] = []
    for id in ids.dropFirst() {
      rest.append(Task { try await mutations.setRead(true, itemID: id, at: t0) })
    }
    // All 49 saved and waiting: one queued compose, joined by the other 48.
    #expect(await eventually { await bridge.joinCount == 48 })
    await world.library.release()
    try await first.value
    for task in rest { try await task.value }

    #expect(await world.library.composes == 2)
    let snapshot = try await world.snapshot()
    #expect(snapshot.ids.isEmpty)
    #expect(snapshot.emptyState == .allCaughtUp)
  }

  /// 6. A change that leaves the snapshot as it was (hiding an item that's already read, so not
  /// shown) rewrites the snapshot but doesn't reload.
  @Test func aChangeThatKeepsTheSnapshotRewritesWithoutReloading() async throws {
    let world = try World(items: ["a", "b"])
    try await world.mutations.setRead(true, itemID: "a", at: t0)
    await world.settle()
    #expect(world.store.writeCount == 1 && world.reloads.count == 1)

    try await world.mutations.setHidden(true, itemID: "a", at: t0.addingTimeInterval(1))
    await world.settle()

    #expect(world.store.writeCount == 2)
    #expect(world.reloads.count == 1)
  }

  /// 6b. AUR-84: re-marking an item that's already read changes nothing, so it tells nobody: no
  /// snapshot write, no reload, no sync.
  @Test func reMarkingAReadItemTellsNobody() async throws {
    let world = try World(items: ["a", "b"])
    try await world.mutations.setRead(true, itemID: "a", at: t0)
    await world.settle()
    #expect(world.store.writeCount == 1 && world.reloads.count == 1 && world.sync.count == 1)

    try await world.mutations.setRead(true, itemID: "a", at: t0.addingTimeInterval(1))
    await world.settle()

    #expect(world.store.writeCount == 1)
    #expect(world.reloads.count == 1)
    #expect(world.sync.count == 1)
  }

  /// 6c. AUR-84: with sync wired in, each mark still updates the widget right away, and tells
  /// sync once.
  @Test func eachMarkStillUpdatesTheWidgetAndTellsSyncOnce() async throws {
    let world = try World(items: ["a", "b", "c"])
    _ = try await world.bridge.update()

    try await world.mutations.setRead(true, itemID: "a", at: t0)
    #expect(try await world.snapshot().hero?.itemID == "b")
    try await world.mutations.setHidden(true, itemID: "c", at: t0)
    #expect(try await world.snapshot().ids == ["b"])
    try await world.mutations.markAllRead(at: t0.addingTimeInterval(1))
    #expect(try await world.snapshot().emptyState == .allCaughtUp)

    #expect(world.sync.count == 3)
    #expect(world.reloads.count == 4)
  }

  /// 7. A widget failure neither fails nor rolls back the mutation.
  @Test func aWidgetFailureDoesNotFailTheMutation() async throws {
    let world = try World(items: ["a"], store: FailingStore())
    try await world.mutations.setRead(true, itemID: "a", at: t0)
    try await world.mutations.setHidden(true, itemID: "a", at: t0)
    try await world.mutations.markAllRead(at: t0)
    await world.settle()
    let state = try #require(try ModelContext(world.container).fetch(FetchDescriptor<ItemState>()).first)
    #expect(state.isRead && state.isHidden)
    #expect(world.reloads.count == 0)
  }

  /// 8. A refresh and a mark racing each other: the final snapshot has both.
  @Test func aRefreshRacingAMarkEndsWithBoth() async throws {
    for _ in 0..<10 {
      let container = try makeContainer()
      let store = InMemoryWidgetSnapshotStore()
      let bridge = FeedRefreshPipeline.todayWidgetBridge(
        container: container, store: store, reloader: Reloads(), clock: FixedTodayClock(t0))
      let coordinator = FeedRefreshPipeline.makeCoordinator(
        container: container,
        transport: ScriptedTransport([
          { _ in http(200, rss([("1", "One"), ("2", "Two")])) },
          { _ in http(200, rss([("1", "One"), ("2", "Two"), ("3", "Three")])) },
        ]),
        now: { t0 },
        postRefresh: PostRefreshDependencies(widgets: bridge))
      _ = await coordinator.refresh(.launch)
      await bridge.waitUntilIdle()
      let before = try #require(try store.read()).ids
      #expect(before.count == 2)
      let mutations = LibraryMutations(context: container.mainContext, libraryChanges: bridge, localChanges: NoLocalChangesSync())

      async let refreshed = coordinator.refresh(.pullToRefresh)
      async let marked: Void = mutations.setRead(true, itemID: before[0], at: t0)
      _ = await refreshed
      try await marked
      await bridge.waitUntilIdle()

      let after = try #require(try store.read()).ids
      #expect(after.count == 2)
      #expect(!after.contains(before[0]))
      #expect(after.contains(before[1]))
    }
  }

  /// r2 B2: the app's hand-off follows the pure gate; off never touches the app group.
  @Test func theAppHandOffFollowsTheGate() throws {
    let container = try makeContainer()
    var probed = false
    let off = FeedRefreshPipeline.appWidgetHandOff(container: container, appGroupEntitled: false) {
      probed = true
      return InMemoryWidgetSnapshotStore()
    }
    guard case .off = off else { Issue.record("expected .off"); return }
    #expect(!probed)
    guard case .bridge = FeedRefreshPipeline.appWidgetHandOff(container: container, appGroupEntitled: true, appGroupStore: { InMemoryWidgetSnapshotStore() })
    else { Issue.record("expected .bridge"); return }
    guard case .misconfigured = FeedRefreshPipeline.appWidgetHandOff(container: container, appGroupEntitled: true, appGroupStore: { nil })
    else { Issue.record("expected .misconfigured"); return }
  }
}
