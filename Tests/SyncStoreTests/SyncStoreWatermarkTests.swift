import Foundation
import SwiftData
import Testing
@testable import SyncStore

@MainActor
struct SyncStoreWatermarkTests {
  private let base = Date(timeIntervalSince1970: 1_700_000_000)

  private func date(_ offset: TimeInterval) -> Date {
    base.addingTimeInterval(offset)
  }

  private func makeContext() throws -> ModelContext {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    return ModelContext(container)
  }

  @discardableResult
  private func insertFeed(_ url: String, in context: ModelContext) -> Feed {
    let feed = Feed(normalizedURL: url)
    context.insert(feed)
    return feed
  }

  @discardableResult
  private func insertItem(
    _ id: String,
    published: Date? = nil,
    updated: Date? = nil,
    feed: Feed,
    in context: ModelContext
  ) -> Item {
    let item = Item(id: id, published: published, updated: updated, feed: feed)
    context.insert(item)
    return item
  }

  private func itemStateCount(_ context: ModelContext) throws -> Int {
    try context.fetchCount(FetchDescriptor<ItemState>())
  }

  private func isRead(_ item: Item, in context: ModelContext) throws -> Bool {
    let itemID = item.id
    let state = try context.fetch(
      FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    ).first
    let settings = try context.fetch(FetchDescriptor<Settings>()).first
    return ReadState.isRead(item, state: state, globalWatermark: settings?.globalMarkAllReadBefore)
  }

  // MARK: - Per-feed

  @Test
  func perFeedMarkAllRead_existingItemsReadZeroUnread_noItemStateRows() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let other = insertFeed("https://b.example/feed", in: context)
    let items = (0..<50).map { insertItem("a|\($0)", published: date(Double($0)), feed: feed, in: context) }
    insertItem("b|1", published: date(1), feed: other, in: context)
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 50)
    #expect(try itemStateCount(context) == 0)

    let stored = MarkAllRead.markAllRead(feed, at: date(100))
    try context.save()

    #expect(stored == date(100))
    #expect(feed.markAllReadBefore == date(100))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)
    #expect(try UnreadQueries.unreadItems(in: feed, context: context).isEmpty)
    for item in items {
      #expect(try isRead(item, in: context))
    }
    // Bulk action is a watermark, not per-item rows.
    #expect(try itemStateCount(context) == 0)
    // Other feeds unaffected.
    #expect(try UnreadQueries.unreadCount(in: other, context: context) == 1)
    #expect(try UnreadQueries.unreadCount(in: context) == 1)
  }

  @Test
  func perFeedWatermarkPersistsAcrossFetch() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    MarkAllRead.markAllRead(feed, at: date(10))
    try context.save()

    let fetched = try context.fetch(FetchDescriptor<Feed>())
    #expect(fetched.count == 1)
    #expect(fetched[0].markAllReadBefore == date(10))
  }

  // MARK: - Global

  @Test
  func globalMarkAllRead_coversAllFeeds_noItemStateRows() throws {
    let context = try makeContext()
    let a = insertFeed("https://a.example/feed", in: context)
    let b = insertFeed("https://b.example/feed", in: context)
    insertItem("a|1", published: date(1), feed: a, in: context)
    insertItem("a|2", published: date(2), feed: a, in: context)
    insertItem("b|1", published: date(3), feed: b, in: context)
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: context) == 3)

    let stored = try MarkAllRead.markAllReadGlobally(in: context, at: date(100))
    try context.save()

    #expect(stored == date(100))
    #expect(try SyncStoreSchema.settings(in: context).globalMarkAllReadBefore == date(100))
    #expect(try UnreadQueries.unreadCount(in: context) == 0)
    #expect(try UnreadQueries.unreadCount(in: a, context: context) == 0)
    #expect(try UnreadQueries.unreadCount(in: b, context: context) == 0)
    #expect(try itemStateCount(context) == 0)
    // Per-feed watermarks untouched by global action.
    #expect(a.markAllReadBefore == nil)
    #expect(b.markAllReadBefore == nil)
  }

  @Test
  func unreadQueriesDoNotInsertSettingsRow() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    insertItem("a|1", published: date(1), feed: feed, in: context)
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: context) == 1)
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 1)
    #expect(try context.fetchCount(FetchDescriptor<Settings>()) == 0)
  }

  // MARK: - Newly arriving items

  @Test
  func newlyArrivingItems_respectWatermarkByDate() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    MarkAllRead.markAllRead(feed, at: date(100))
    try context.save()

    // Arrive after the watermark was set.
    let older = insertItem("a|old", published: date(50), feed: feed, in: context)
    let boundary = insertItem("a|edge", published: date(100), feed: feed, in: context)
    let newer = insertItem("a|new", published: date(101), feed: feed, in: context)
    let updatedOnly = insertItem("a|upd", updated: date(99), feed: feed, in: context)
    let updatedOnlyNewer = insertItem("a|upd-new", updated: date(150), feed: feed, in: context)
    let undated = insertItem("a|undated", feed: feed, in: context)
    try context.save()

    #expect(try isRead(older, in: context))
    #expect(try isRead(boundary, in: context))
    #expect(try isRead(updatedOnly, in: context))
    #expect(try !isRead(newer, in: context))
    #expect(try !isRead(updatedOnlyNewer, in: context))
    #expect(try !isRead(undated, in: context))
    #expect(try itemStateCount(context) == 0)

    let unreadIDs = Set(try UnreadQueries.unreadItems(in: feed, context: context).map(\.id))
    #expect(unreadIDs == ["a|new", "a|upd-new", "a|undated"])
  }

  @Test
  func publishedTakesPrecedenceOverUpdated() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(200), updated: date(50), feed: feed, in: context)
    MarkAllRead.markAllRead(feed, at: date(100))
    try context.save()

    #expect(ReadState.watermarkDate(for: item) == date(200))
    #expect(try !isRead(item, in: context))
  }

  @Test
  func globalWatermarkCoversNewlyArrivingItemsInNewFeeds() throws {
    let context = try makeContext()
    try MarkAllRead.markAllReadGlobally(in: context, at: date(100))
    try context.save()

    let feed = insertFeed("https://new.example/feed", in: context)
    let old = insertItem("n|old", published: date(10), feed: feed, in: context)
    let fresh = insertItem("n|fresh", published: date(150), feed: feed, in: context)
    try context.save()

    #expect(try isRead(old, in: context))
    #expect(try !isRead(fresh, in: context))
    #expect(try UnreadQueries.unreadCount(in: context) == 1)
  }

  // MARK: - Explicit ItemState interplay

  @Test
  func explicitMarkUnreadAfterWatermark_restoresUnread() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    MarkAllRead.markAllRead(feed, at: date(100))
    try context.save()
    #expect(try isRead(item, in: context))

    let state = ItemState(itemID: item.id)
    state.markRead(false, at: date(150))
    context.insert(state)
    try context.save()

    #expect(try !isRead(item, in: context))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 1)

    // A later mark-all-read supersedes the explicit unread.
    MarkAllRead.markAllRead(feed, at: date(200))
    try context.save()
    #expect(try isRead(item, in: context))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)
  }

  @Test
  func explicitUnreadBeforeWatermark_isSupersededByWatermark() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    let state = ItemState(itemID: item.id)
    state.markRead(false, at: date(50))
    context.insert(state)
    try MarkAllRead.markAllReadGlobally(in: context, at: date(100))
    try context.save()

    #expect(try isRead(item, in: context))
  }

  @Test
  func explicitMarkUnreadAfterGlobalWatermark_restoresUnread() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    try MarkAllRead.markAllReadGlobally(in: context, at: date(100))
    let state = ItemState(itemID: item.id)
    state.markRead(false, at: date(101))
    context.insert(state)
    try context.save()

    #expect(try !isRead(item, in: context))
    #expect(try UnreadQueries.unreadCount(in: context) == 1)
  }

  @Test
  func explicitMarkRead_worksIndependentlyOfWatermarks() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let covered = insertItem("a|1", published: date(1), feed: feed, in: context)
    let fresh = insertItem("a|2", published: date(500), feed: feed, in: context)
    let undated = insertItem("a|3", feed: feed, in: context)
    try context.save()

    let s1 = ItemState(itemID: fresh.id)
    s1.markRead(at: date(10))
    let s2 = ItemState(itemID: undated.id)
    s2.markRead(at: date(10))
    context.insert(s1)
    context.insert(s2)
    MarkAllRead.markAllRead(feed, at: date(100))
    try context.save()

    // isRead == true always wins, even with readChangedAt before the watermark and item outside it.
    #expect(try isRead(fresh, in: context))
    #expect(try isRead(undated, in: context))
    #expect(try isRead(covered, in: context))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)
    // Only the two explicit rows exist.
    #expect(try itemStateCount(context) == 2)
  }

  @Test
  func hiddenItemsExcludedFromUnread() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    insertItem("a|2", published: date(2), feed: feed, in: context)
    let state = ItemState(itemID: item.id)
    state.markHidden(at: date(5))
    context.insert(state)
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 1)
    #expect(try UnreadQueries.unreadItems(in: context).map(\.id) == ["a|2"])
  }

  // MARK: - Watermark advancement

  @Test
  func watermarksAreMonotonic() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let settings = try SyncStoreSchema.settings(in: context)

    #expect(MarkAllRead.markAllRead(feed, at: date(100)) == date(100))
    #expect(MarkAllRead.markAllRead(feed, at: date(50)) == date(100))
    #expect(feed.markAllReadBefore == date(100))
    #expect(MarkAllRead.markAllRead(feed, at: date(200)) == date(200))
    #expect(feed.markAllReadBefore == date(200))

    #expect(MarkAllRead.markAllReadGlobally(settings, at: date(100)) == date(100))
    #expect(MarkAllRead.markAllReadGlobally(settings, at: date(10)) == date(100))
    #expect(settings.globalMarkAllReadBefore == date(100))
    #expect(MarkAllRead.markAllReadGlobally(settings, at: date(300)) == date(300))
    #expect(settings.globalMarkAllReadBefore == date(300))
  }

  @Test
  func feedAndGlobalWatermarksCombine_latestCoveringGoverns() throws {
    let feedWM = date(100)
    let globalWM = date(200)

    #expect(ReadState.coveringWatermark(itemDate: date(50), feedWatermark: feedWM, globalWatermark: globalWM) == globalWM)
    #expect(ReadState.coveringWatermark(itemDate: date(150), feedWatermark: feedWM, globalWatermark: globalWM) == globalWM)
    #expect(ReadState.coveringWatermark(itemDate: date(250), feedWatermark: feedWM, globalWatermark: globalWM) == nil)
    #expect(ReadState.coveringWatermark(itemDate: nil, feedWatermark: feedWM, globalWatermark: globalWM) == nil)

    // Unread at 150 beats feed watermark (100) but not the global one (200).
    let state = ItemState(itemID: "x", isRead: false, readChangedAt: date(150))
    #expect(ReadState.isRead(itemDate: date(50), state: state, feedWatermark: feedWM, globalWatermark: globalWM))
    #expect(!ReadState.isRead(itemDate: date(50), state: state, feedWatermark: feedWM, globalWatermark: nil))
  }

  // MARK: - Across devices (simulated)

  @Test
  func secondDeviceWithOnlyWatermark_seesSameEffectiveRead() throws {
    let url = "https://a.example/feed"

    // Device A: existing items, mark all read.
    let deviceA = try makeContext()
    let feedA = insertFeed(url, in: deviceA)
    let itemA = insertItem("a|1", published: date(10), feed: feedA, in: deviceA)
    let settingsA = try SyncStoreSchema.settings(in: deviceA)
    MarkAllRead.markAllRead(feedA, at: date(100))
    MarkAllRead.markAllReadGlobally(settingsA, at: date(80))
    try deviceA.save()
    #expect(try isRead(itemA, in: deviceA))
    #expect(try itemStateCount(deviceA) == 0)

    // Device B: separate container. Only the synced watermark values arrive (no ItemState).
    let deviceB = try makeContext()
    let feedB = insertFeed(url, in: deviceB)
    feedB.markAllReadBefore = feedA.markAllReadBefore
    try SyncStoreSchema.settings(in: deviceB).globalMarkAllReadBefore = settingsA.globalMarkAllReadBefore
    // Mirrored item fetched independently on B, plus items newly arriving on B.
    let mirrored = insertItem("a|1", published: date(10), feed: feedB, in: deviceB)
    let arrivedCovered = insertItem("a|2", published: date(90), feed: feedB, in: deviceB)
    let arrivedFresh = insertItem("a|3", published: date(120), feed: feedB, in: deviceB)
    let otherFeed = insertFeed("https://b.example/feed", in: deviceB)
    let otherCovered = insertItem("b|1", published: date(70), feed: otherFeed, in: deviceB)
    let otherFresh = insertItem("b|2", published: date(85), feed: otherFeed, in: deviceB)
    try deviceB.save()

    #expect(try itemStateCount(deviceB) == 0)
    #expect(try isRead(mirrored, in: deviceB) == isRead(itemA, in: deviceA))
    #expect(try isRead(mirrored, in: deviceB))
    #expect(try isRead(arrivedCovered, in: deviceB))
    #expect(try !isRead(arrivedFresh, in: deviceB))
    #expect(try isRead(otherCovered, in: deviceB))   // global watermark 80
    #expect(try !isRead(otherFresh, in: deviceB))
    #expect(try UnreadQueries.unreadCount(in: feedB, context: deviceB) == 1)
    #expect(Set(try UnreadQueries.unreadItems(in: deviceB).map(\.id)) == ["a|3", "b|2"])
  }

  // MARK: - Pure filter

  @Test
  func pureFilterRespectsWatermarksAndStates() throws {
    let feed = Feed(normalizedURL: "https://a.example/feed", markAllReadBefore: date(100))
    let items = [
      Item(id: "1", published: date(50), feed: feed),
      Item(id: "2", published: date(150), feed: feed),
      Item(id: "3", published: date(60), feed: feed),
      Item(id: "4", published: date(160), feed: feed),
    ]
    let unreadAgain = ItemState(itemID: "3", isRead: false, readChangedAt: date(120))
    let readExplicit = ItemState(itemID: "4", isRead: true, readChangedAt: date(170))

    let unread = UnreadQueries.unreadItems(
      items,
      statesByItemID: ["3": unreadAgain, "4": readExplicit],
      globalWatermark: nil
    )
    #expect(unread.map(\.id) == ["2", "3"])

    let unreadWithGlobal = UnreadQueries.unreadItems(
      items,
      statesByItemID: ["3": unreadAgain, "4": readExplicit],
      globalWatermark: date(155)
    )
    #expect(unreadWithGlobal.isEmpty)
  }
}
