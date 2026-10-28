import Following
import Foundation
import SwiftData
import SyncStore
import Testing
@testable import FollowingLibrary

/// Following's edits (AUR-49 stories 17, 22, 54, 57).
@MainActor
struct FollowingActionsTests {
  let container: ModelContainer
  var context: ModelContext { container.mainContext }
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
  }

  /// Records calls; stands in for `LibraryMutations` to prove the path.
  final class MarkAllReadSpy: FeedMarkAllReading {
    var calls: [(String, Date)] = []
    var error: (any Error)?
    func markAllRead(feedID: String, at date: Date) async throws {
      if let error { throw error }
      calls.append((feedID, date))
    }
  }

  final class Counter { var count = 0 }

  private func feed(_ id: String, items: Int) -> Feed {
    let feed = Feed(normalizedURL: id, title: id)
    context.insert(feed)
    for i in 0..<items { context.insert(Item(id: "\(id)#\(i)", published: t0, firstSeenAt: t0, feed: feed)) }
    return feed
  }

  private func feedIDs() throws -> [String] {
    try context.fetch(FetchDescriptor<Feed>()).map(\.normalizedURL).sorted()
  }

  @Test func markAllReadGoesOnlyThroughTheSeamWithTheClocksDate() async throws {
    _ = feed("a", items: 1)
    try context.save()
    let spy = MarkAllReadSpy()
    let changes = Counter()
    let actions = FollowingActions(context: context, markAllRead: spy, now: { self.t0 }, didChange: { changes.count += 1 })
    try await actions.markAllRead(feedID: "a")
    #expect(spy.calls.map(\.0) == ["a"])
    #expect(spy.calls.map(\.1) == [t0])
    #expect(changes.count == 1)

    spy.error = FollowingActionError.feedNotFound("a")
    await #expect(throws: FollowingActionError.feedNotFound("a")) { try await actions.markAllRead(feedID: "a") }
    #expect(changes.count == 1, "a failed mark-all-read reports no change")
  }

  @Test func theInterimMarkAllReadAdvancesTheFeedsWatermark() async throws {
    let a = feed("a", items: 2)
    try context.save()
    let interim = InterimFeedMarkAllRead(context: context)
    try await interim.markAllRead(feedID: "a", at: t0.addingTimeInterval(60))
    let states = try context.fetch(FetchDescriptor<ItemState>())
    let settings = try SyncStoreSchema.existingSettings(in: context)
    #expect(a.items.allSatisfy { !ReadState.isUnread($0, state: nil, settings: settings) })
    #expect(FollowingSnapshot.feeds([a], states: states, settings: settings).first?.unreadCount == 0)
    #expect(!context.hasChanges, "saved")
    await #expect(throws: FollowingActionError.feedNotFound("zz")) {
      try await interim.markAllRead(feedID: "zz", at: t0)
    }
  }

  @Test func unsubscribingSeveralFeedsRemovesThemInOneSaveAndKeepsStarredItems() throws {
    _ = feed("a", items: 2)
    _ = feed("b", items: 1)
    _ = feed("c", items: 1)
    let starred = ItemState(itemID: "a#0")
    starred.markStarred(true, at: t0)
    context.insert(starred)
    try context.save()
    let changes = Counter()
    let actions = FollowingActions(context: context, markAllRead: MarkAllReadSpy(), didChange: { changes.count += 1 })

    try actions.unsubscribe(feedIDs: ["a", "b", "gone"])
    #expect(try feedIDs() == ["c"])
    let items = try context.fetch(FetchDescriptor<Item>()).map(\.id).sorted()
    #expect(items == ["a#0", "c#0"], "the starred item stays (in Saved)")
    #expect(changes.count == 1)
    #expect(!context.hasChanges)

    try actions.unsubscribe(feedIDs: ["gone"])
    #expect(changes.count == 1, "nothing to remove is no change")
  }

  @Test func unsubscribingOneFeedLeavesTheOthers() throws {
    _ = feed("a", items: 1)
    _ = feed("b", items: 1)
    try context.save()
    try FollowingActions(context: context, markAllRead: MarkAllReadSpy()).unsubscribe(feedIDs: ["b"])
    #expect(try feedIDs() == ["a"])
  }

  @Test func renameSetsTheCustomTitleAndBlankRestoresTheFeedsOwn() throws {
    let a = feed("a", items: 0)
    try context.save()
    let changes = Counter()
    let actions = FollowingActions(context: context, markAllRead: MarkAllReadSpy(), didChange: { changes.count += 1 })

    try actions.rename(feedID: "a", to: "  Mine ")
    #expect(a.customTitle == "Mine")
    try actions.rename(feedID: "a", to: "Mine")
    #expect(changes.count == 1, "the same name is no change")
    try actions.rename(feedID: "a", to: "   ")
    #expect(a.customTitle == nil)
    #expect(changes.count == 2)
    #expect(throws: FollowingActionError.feedNotFound("zz")) { try actions.rename(feedID: "zz", to: "x") }
  }
}
