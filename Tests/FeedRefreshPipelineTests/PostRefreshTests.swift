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
  private(set) var counts: [Int] = []
  func setUnreadBadge(_ count: Int) async { counts.append(count) }
}

actor RecordingWidgetBridge: WidgetBridging {
  private(set) var handOffs = 0
  func refreshDidWrite() async { handOffs += 1 }
}

@MainActor
private func makeContainer(showUnreadBadge: Bool = true) throws -> ModelContainer {
  let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
  container.mainContext.insert(Feed(normalizedURL: feedID))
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
      badge: badge,
      widgets: widgets)

    let report = await coordinator.refresh(.launch)

    #expect(report.succeeded == [feedID])
    let context = ModelContext(container)
    let feed = try #require(try context.fetch(FetchDescriptor<Feed>()).first)
    #expect(feed.etag == "\"v1\"")
    #expect(feed.lastModified == "Mon, 01 Jan 2026 00:00:00 GMT")
    #expect(try context.fetch(FetchDescriptor<Item>()).count == 2)
    #expect(await badge.counts == [2])
    #expect(await widgets.handOffs == 1)
  }

  @Test func badgeRespectsReadStateAndIsClearedWhenDisabled() async throws {
    let container = try makeContainer(showUnreadBadge: false)
    let badge = RecordingBadge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, rss([("1", "One")])) }]),
      now: { t0 },
      badge: badge,
      widgets: RecordingWidgetBridge())
    _ = await coordinator.refresh(.pullToRefresh)
    #expect(await badge.counts == [0])
  }

  @Test func readItemsDoNotCountTowardTheBadge() async throws {
    let container = try makeContainer()
    container.mainContext.insert(ItemState(itemID: "1", isRead: true, readChangedAt: t0))
    try container.mainContext.save()
    let badge = RecordingBadge()
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container,
      transport: ScriptedTransport([{ _ in http(200, rss([("1", "One"), ("2", "Two")])) }]),
      now: { t0 },
      badge: badge,
      widgets: RecordingWidgetBridge())
    _ = await coordinator.refresh(.launch)
    #expect(await badge.counts == [1])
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
      badge: RecordingBadge(),
      widgets: RecordingWidgetBridge())
    _ = await coordinator.refresh(.backgroundTask)
    let item = try #require(try ModelContext(container).fetch(
      FetchDescriptor<Item>(predicate: #Predicate { $0.id == "old" })).first)
    #expect(item.retentionStatus == .referenceOnly)
    #expect(item.contentHTML == nil)
  }

  @Test func maintenanceReportsDemotionsAndBadgeCount() async throws {
    let container = try makeContainer(showUnreadBadge: true)
    let writer = FeedLibraryWriter(modelContainer: container)
    let result = try await writer.runPostRefreshMaintenance(at: t0)
    #expect(result == PostRefreshMaintenanceResult(demotedItemIDs: [], unreadBadgeCount: 0))
  }
}
