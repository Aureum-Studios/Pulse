import FeedHealth
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import Testing
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-38 test seam: refresh results reach the store and the
// badge. The production coordinator writes items + validators through SyncStore, then runs
// retention, sets the unread badge (only when enabled; local, no push) and hands off to widgets.

actor RecordingBadge: UnreadBadgeSetting {
  private(set) var updates: [UnreadBadgeUpdate] = []
  func apply(_ update: UnreadBadgeUpdate) async { updates.append(update) }
}

actor RecordingWidgetBridge: WidgetBridging {
  private(set) var handOffs = 0
  func refreshDidWrite() async { handOffs += 1 }
}

/// In-memory library subscribed to `feeds` (default: the shared `feedID`), with the unread badge
/// setting as given. Shared by the pipeline suites.
@MainActor
func makeContainer(feeds: [String] = [feedID], showUnreadBadge: Bool = true) throws -> ModelContainer {
  let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
  for id in feeds { container.mainContext.insert(Feed(normalizedURL: id)) }
  try SyncStoreSchema.settings(in: container.mainContext).showUnreadBadge = showUnreadBadge
  try container.mainContext.save()
  return container
}

@MainActor
struct PostRefreshTests {
  @Test func refreshWritesItemsAndValidatorsThenSetsBadgeAndHandsOffToWidgets() async throws {
    let container = try makeContainer()
    let badge = RecordingBadge()
    let widgets = RecordingWidgetBridge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in
        http(200, rss([("1", "One"), ("2", "Two")]), headers: ["ETag": "\"v1\"", "Last-Modified": "Mon, 01 Jan 2026 00:00:00 GMT"])
      }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: badge, widgets: widgets))

    let report = await coordinator.refresh(.launch)

    #expect(report.succeeded == [feedID])
    let context = ModelContext(container)
    let feed = try #require(try context.fetch(FetchDescriptor<Feed>()).first)
    #expect(feed.etag == "\"v1\"")
    #expect(feed.lastModified == "Mon, 01 Jan 2026 00:00:00 GMT")
    #expect(try context.fetch(FetchDescriptor<Item>()).count == 2)
    #expect(await badge.updates == [.count(2)])
    #expect(await widgets.handOffs == 1)
  }

  /// AUR-41: with `lastRefresh` set, makeCoordinator runs the post-refresh step and the
  /// last-refresh recorder.
  @Test func makeCoordinatorRunsStepAndLastRefreshRecorder() async throws {
    let container = try makeContainer()
    let badge = RecordingBadge()
    let store = InMemoryLastRefreshStore()
    var deps = PostRefreshDependencies(badge: badge, widgets: RecordingWidgetBridge())
    deps.lastRefresh = store
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, rss([("1", "One")])) }]),
      now: { t0 },
      postRefresh: deps)
    _ = await coordinator.refresh(.launch)
    #expect(await badge.updates.count == 1)
    #expect(store.lastSuccessfulRefresh == t0)
  }

  @Test func disabledBadgeSendsOff() async throws {
    let container = try makeContainer(showUnreadBadge: false)
    let badge = RecordingBadge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, rss([("1", "One")])) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: badge, widgets: RecordingWidgetBridge()))
    _ = await coordinator.refresh(.pullToRefresh)
    #expect(await badge.updates == [.off])
  }

  @Test func readItemsDoNotCountTowardTheBadge() async throws {
    let container = try makeContainer()
    let badge = RecordingBadge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([
        { _ in http(200, rss([("1", "One"), ("2", "Two")])) },
        { _ in http(304) },
      ]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: badge, widgets: RecordingWidgetBridge()))
    _ = await coordinator.refresh(.launch)
    // Item ids are derived by FeedFetching, so mark whichever stored item exists first as read.
    let context = ModelContext(container)
    let first = try #require(try context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)])).first)
    context.insert(ItemState(itemID: first.id, isRead: true, readChangedAt: t0))
    try context.save()
    _ = await coordinator.refresh(.pullToRefresh)
    #expect(await badge.updates == [.count(2), .count(1)])
  }

  @Test func retentionRunsAfterRefresh() async throws {
    let container = try makeContainer()
    let feed = try #require(try container.mainContext.fetch(FetchDescriptor<Feed>()).first)
    let old = t0.addingTimeInterval(-(ContentRetention.fullContentWindow + 86_400))
    container.mainContext.insert(Item(
      id: "old", published: old, contentHTML: "<p>old body</p>", firstSeenAt: old, feed: feed))
    try container.mainContext.save()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(304) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: RecordingBadge(), widgets: RecordingWidgetBridge()))
    _ = await coordinator.refresh(.backgroundTask)
    let item = try #require(try ModelContext(container).fetch(
      FetchDescriptor<Item>(predicate: #Predicate { $0.id == "old" })).first)
    #expect(item.retentionStatus == .referenceOnly)
    #expect(item.contentHTML == nil)
  }

  @Test func starredItemSurvivesPostRefreshRetention() async throws {
    let container = try makeContainer()
    let feed = try #require(try container.mainContext.fetch(FetchDescriptor<Feed>()).first)
    let old = t0.addingTimeInterval(-(ContentRetention.fullContentWindow + 86_400))
    container.mainContext.insert(Item(
      id: "starred", published: old, contentHTML: "<p>keep me</p>", firstSeenAt: old, feed: feed))
    container.mainContext.insert(Item(
      id: "plain", published: old, contentHTML: "<p>old body</p>", firstSeenAt: old, feed: feed))
    container.mainContext.insert(ItemState(itemID: "starred", isStarred: true, starredChangedAt: old))
    try container.mainContext.save()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(304) }]),
      now: { t0 },
      postRefresh: PostRefreshDependencies(badge: RecordingBadge(), widgets: RecordingWidgetBridge()))
    _ = await coordinator.refresh(.launch)
    let items = try ModelContext(container).fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)]))
    #expect(items.map(\.id) == ["plain", "starred"])
    #expect(items[0].retentionStatus == .referenceOnly && items[0].contentHTML == nil)
    #expect(items[1].retentionStatus == .full && items[1].contentHTML == "<p>keep me</p>")
  }

  @Test func maintenanceFailureSkipsBadgeButStillHandsOffToWidgets() async {
    let badge = RecordingBadge()
    let widgets = RecordingWidgetBridge()
    let step = PostRefreshStep(
      maintenance: FailingMaintenance(), badge: badge, widgets: widgets, now: { t0 })
    await step.refreshDidFinish(RefreshReport(trigger: .launch))
    #expect(await badge.updates.isEmpty)
    #expect(await widgets.handOffs == 1)
  }

  @Test func maintenanceCountsUnreadWhenBadgeEnabled() async throws {
    let container = try makeContainer(showUnreadBadge: true)
    let result = try await PostRefreshMaintenance(modelContainer: container).run(at: t0)
    #expect(result == PostRefreshMaintenanceResult(demotedItemIDs: [], badge: .count(0)))
  }

  @Test func maintenanceReportsBadgeOffWhenDisabled() async throws {
    let container = try makeContainer(showUnreadBadge: false)
    let result = try await PostRefreshMaintenance(modelContainer: container).run(at: t0)
    #expect(result.badge == .off)
  }
}

private struct MaintenanceFailed: Error {}

private struct FailingMaintenance: PostRefreshMaintaining {
  func run(at now: Date) async throws -> PostRefreshMaintenanceResult { throw MaintenanceFailed() }
}
