import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// Background reader used to prove `UnreadQueries` and the global mark-all-read path are callable
/// from a `@ModelActor` (no `@MainActor` isolation).
@ModelActor
actor BackgroundUnreadReader {
  func unreadCount() throws -> Int {
    try UnreadQueries.unreadCount(in: modelContext)
  }

  func unreadCount(feedURL: String) throws -> Int {
    let descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedURL })
    guard let feed = try modelContext.fetch(descriptor).first else { return 0 }
    return try UnreadQueries.unreadCount(in: feed, context: modelContext)
  }

  func markAllReadGlobally(at date: Date) throws -> Date {
    let stored = try SyncStoreSchema.advanceGlobalMarkAllRead(in: modelContext, to: date)
    try modelContext.save()
    return stored
  }

  func hasSettingsRow() throws -> Bool {
    try SyncStoreSchema.existingSettings(in: modelContext) != nil
  }
}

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

  /// `firstSeenAt` defaults to "seen when published" (`published ?? updatedAt ?? date(0)`), so a
  /// dated item's coverage date equals its feed date unless a test injects a later arrival.
  @discardableResult
  private func insertItem(
    _ id: String,
    published: Date? = nil,
    updatedAt: Date? = nil,
    firstSeenAt: Date? = nil,
    feed: Feed,
    in context: ModelContext
  ) -> Item {
    let item = Item(
      id: id,
      published: published,
      updatedAt: updatedAt,
      firstSeenAt: firstSeenAt ?? published ?? updatedAt ?? date(0),
      feed: feed
    )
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
    return ReadState.isRead(item, state: state, settings: try SyncStoreSchema.existingSettings(in: context))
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

    let stored = feed.advanceMarkAllRead(to: date(100))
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
    feed.advanceMarkAllRead(to: date(10))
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

    let stored = try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
    try context.save()

    #expect(stored == date(100))
    #expect(try SyncStoreSchema.existingSettings(in: context)?.globalMarkAllReadBefore == date(100))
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
    #expect(try SyncStoreSchema.existingSettings(in: context) == nil)
    #expect(try context.fetchCount(FetchDescriptor<Settings>()) == 0)
  }

  // MARK: - Coverage of everything present at mark time (B1)

  @Test
  func undatedItemsPresentAtMarkTime_perFeed_zeroUnread() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let undated = (0..<3).map { insertItem("a|u\($0)", firstSeenAt: date(Double(10 + $0)), feed: feed, in: context) }
    insertItem("a|d", published: date(5), feed: feed, in: context)
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 4)

    feed.advanceMarkAllRead(to: date(100))
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)
    for item in undated {
      #expect(ReadState.coverageDate(for: item) == item.firstSeenAt)
      #expect(try isRead(item, in: context))
    }
    #expect(try itemStateCount(context) == 0)
  }

  @Test
  func undatedItemsPresentAtMarkTime_global_zeroUnread() throws {
    let context = try makeContext()
    let a = insertFeed("https://a.example/feed", in: context)
    let b = insertFeed("https://b.example/feed", in: context)
    insertItem("a|u", firstSeenAt: date(10), feed: a, in: context)
    insertItem("b|u", firstSeenAt: date(20), feed: b, in: context)
    insertItem("b|d", published: date(30), feed: b, in: context)
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: context) == 3)

    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
    try context.save()

    #expect(try UnreadQueries.unreadCount(in: context) == 0)
    #expect(try UnreadQueries.unreadCount(in: a, context: context) == 0)
    #expect(try UnreadQueries.unreadCount(in: b, context: context) == 0)
  }

  /// Real clock: items inserted with the default `firstSeenAt` (`.now`) and then marked at `.now`
  /// are all covered, whether they are undated or future-dated.
  @Test
  func defaultFirstSeenAt_markAllReadNow_coversUndatedAndFutureDated() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    context.insert(Item(id: "a|undated", feed: feed))
    context.insert(Item(id: "a|future", published: Date.now.addingTimeInterval(86_400 * 365), feed: feed))
    context.insert(Item(id: "a|past", published: Date.now.addingTimeInterval(-86_400), feed: feed))
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 3)

    feed.advanceMarkAllRead(to: .now)
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)

    // Global path, separate feed.
    let other = insertFeed("https://b.example/feed", in: context)
    context.insert(Item(id: "b|undated", feed: other))
    context.insert(Item(id: "b|future", published: Date.now.addingTimeInterval(86_400 * 30), feed: other))
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: context) == 2)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: .now)
    try context.save()
    #expect(try UnreadQueries.unreadCount(in: context) == 0)
  }

  @Test
  func futureDatedItemsPresentAtMarkTime_areRead_perFeedAndGlobal() throws {
    let context = try makeContext()
    let a = insertFeed("https://a.example/feed", in: context)
    let b = insertFeed("https://b.example/feed", in: context)
    // Present at T=100, but feed dates are far in the future.
    let futureA = insertItem("a|future", published: date(10_000), firstSeenAt: date(10), feed: a, in: context)
    let futureUpdatedB = insertItem("b|future", updatedAt: date(5_000), firstSeenAt: date(20), feed: b, in: context)
    try context.save()

    #expect(ReadState.coverageDate(for: futureA) == date(10))
    #expect(ReadState.coverageDate(for: futureUpdatedB) == date(20))

    a.advanceMarkAllRead(to: date(100))
    try context.save()
    #expect(try isRead(futureA, in: context))
    #expect(try !isRead(futureUpdatedB, in: context))

    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
    try context.save()
    #expect(try isRead(futureUpdatedB, in: context))
    #expect(try UnreadQueries.unreadCount(in: context) == 0)

    // A future-dated item that arrives after T is not covered (clamped to its arrival).
    let lateFuture = insertItem("a|late", published: date(10_000), firstSeenAt: date(150), feed: a, in: context)
    try context.save()
    #expect(try !isRead(lateFuture, in: context))
    #expect(try UnreadQueries.unreadCount(in: context) == 1)
  }

  // MARK: - Newly arriving items

  @Test
  func newlyArrivingItems_respectWatermarkByDate() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    feed.advanceMarkAllRead(to: date(100))
    try context.save()

    // Arrive (firstSeenAt 110) after the watermark was set.
    let arrival = date(110)
    let older = insertItem("a|old", published: date(50), firstSeenAt: arrival, feed: feed, in: context)
    let boundary = insertItem("a|edge", published: date(100), firstSeenAt: arrival, feed: feed, in: context)
    let newer = insertItem("a|new", published: date(101), firstSeenAt: arrival, feed: feed, in: context)
    let updatedOnly = insertItem("a|upd", updatedAt: date(99), firstSeenAt: arrival, feed: feed, in: context)
    let updatedOnlyNewer = insertItem("a|upd-new", updatedAt: date(150), firstSeenAt: arrival, feed: feed, in: context)
    let undated = insertItem("a|undated", firstSeenAt: arrival, feed: feed, in: context)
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
  func publishedTakesPrecedenceOverUpdatedAt() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    feed.advanceMarkAllRead(to: date(100))
    // Arrives after T: coverage = min(published 200, firstSeenAt 150) = 150, not updatedAt 50.
    let item = insertItem("a|1", published: date(200), updatedAt: date(50), firstSeenAt: date(150), feed: feed, in: context)
    try context.save()

    #expect(ReadState.coverageDate(for: item) == date(150))
    #expect(try !isRead(item, in: context))
  }

  @Test
  func updatedAtRoundTripsWithoutAlias() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    insertItem("a|1", updatedAt: date(42), firstSeenAt: date(43), feed: feed, in: context)
    try context.save()

    let fetched = try context.fetch(FetchDescriptor<Item>())
    #expect(fetched.count == 1)
    #expect(fetched[0].updatedAt == date(42))
    #expect(fetched[0].firstSeenAt == date(43))
    let byUpdatedAt = try context.fetch(
      FetchDescriptor<Item>(predicate: #Predicate { $0.updatedAt != nil })
    )
    #expect(byUpdatedAt.count == 1)
  }

  @Test
  func firstSeenAtDefaultsToInsertTime() {
    let before = Date.now
    let item = Item(id: "x")
    let after = Date.now
    #expect(item.firstSeenAt >= before)
    #expect(item.firstSeenAt <= after)
  }

  @Test
  func globalWatermarkCoversNewlyArrivingItemsInNewFeeds() throws {
    let context = try makeContext()
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
    try context.save()

    let feed = insertFeed("https://new.example/feed", in: context)
    let old = insertItem("n|old", published: date(10), firstSeenAt: date(120), feed: feed, in: context)
    let fresh = insertItem("n|fresh", published: date(150), firstSeenAt: date(120), feed: feed, in: context)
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
    feed.advanceMarkAllRead(to: date(100))
    try context.save()
    #expect(try isRead(item, in: context))

    let state = ItemState(itemID: item.id)
    state.markRead(false, at: date(150))
    context.insert(state)
    try context.save()

    #expect(try !isRead(item, in: context))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 1)

    // A later mark-all-read supersedes the explicit unread.
    feed.advanceMarkAllRead(to: date(200))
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
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
    try context.save()

    #expect(try isRead(item, in: context))
  }

  @Test
  func explicitUnreadTiedWithWatermark_watermarkWins() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    let state = ItemState(itemID: item.id)
    state.markRead(false, at: date(100))
    context.insert(state)
    feed.advanceMarkAllRead(to: date(100))
    try context.save()

    // readChangedAt == watermark → read (unread must be strictly after to win).
    #expect(try isRead(item, in: context))
    #expect(try UnreadQueries.unreadCount(in: feed, context: context) == 0)

    // Same tie via the global watermark.
    let other = insertFeed("https://b.example/feed", in: context)
    let otherItem = insertItem("b|1", published: date(1), feed: other, in: context)
    let otherState = ItemState(itemID: otherItem.id)
    otherState.markRead(false, at: date(300))
    context.insert(otherState)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(300))
    try context.save()
    #expect(try isRead(otherItem, in: context))

    // Pure policy: one tick later the explicit unread wins.
    let later = ItemState(itemID: "x", isRead: false, readChangedAt: date(100.001))
    let watermarks = ReadWatermarks(feed: date(100), global: nil)
    #expect(!ReadState.isRead(coverageDate: date(1), state: later, watermarks: watermarks))
    let tie = ItemState(itemID: "x", isRead: false, readChangedAt: date(100))
    #expect(ReadState.isRead(coverageDate: date(1), state: tie, watermarks: watermarks))
  }

  @Test
  func explicitMarkUnreadAfterGlobalWatermark_restoresUnread() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let item = insertItem("a|1", published: date(1), feed: feed, in: context)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(100))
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
    let fresh = insertItem("a|2", published: date(500), firstSeenAt: date(500), feed: feed, in: context)
    let undated = insertItem("a|3", firstSeenAt: date(600), feed: feed, in: context)
    try context.save()

    let s1 = ItemState(itemID: fresh.id)
    s1.markRead(at: date(10))
    let s2 = ItemState(itemID: undated.id)
    s2.markRead(at: date(10))
    context.insert(s1)
    context.insert(s2)
    feed.advanceMarkAllRead(to: date(100))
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

  // MARK: - Watermark advancement (grow-only)

  @Test
  func advanceIsMonotonic_staleOrOutOfOrderApplyNeverRegresses() throws {
    let context = try makeContext()
    let feed = insertFeed("https://a.example/feed", in: context)
    let settings = try SyncStoreSchema.settings(in: context)
    let item = insertItem("a|1", published: date(150), feed: feed, in: context)

    // nil → set.
    #expect(feed.markAllReadBefore == nil)
    // In order: 100 then 200 → 200.
    #expect(feed.advanceMarkAllRead(to: date(100)) == date(100))
    #expect(feed.advanceMarkAllRead(to: date(200)) == date(200))
    #expect(feed.markAllReadBefore == date(200))
    // Stale apply: 100 after 200 stays 200.
    #expect(feed.advanceMarkAllRead(to: date(100)) == date(200))
    #expect(feed.markAllReadBefore == date(200))
    try context.save()
    #expect(try isRead(item, in: context))

    // Out of order on a fresh feed: 200 then 100 stays 200.
    let other = insertFeed("https://b.example/feed", in: context)
    #expect(other.advanceMarkAllRead(to: date(200)) == date(200))
    #expect(other.advanceMarkAllRead(to: date(100)) == date(200))
    #expect(other.markAllReadBefore == date(200))

    // Global: same contract.
    #expect(settings.advanceGlobalMarkAllRead(to: date(100)) == date(100))
    #expect(settings.advanceGlobalMarkAllRead(to: date(200)) == date(200))
    #expect(settings.advanceGlobalMarkAllRead(to: date(100)) == date(200))
    #expect(settings.globalMarkAllReadBefore == date(200))
    #expect(try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date(50)) == date(200))
    try context.save()
    #expect(try SyncStoreSchema.existingSettings(in: context)?.globalMarkAllReadBefore == date(200))

    let fresh = Settings()
    #expect(fresh.advanceGlobalMarkAllRead(to: date(200)) == date(200))
    #expect(fresh.advanceGlobalMarkAllRead(to: date(100)) == date(200))
  }

  @Test
  func feedAndGlobalWatermarksCombine_latestCoveringGoverns() throws {
    let watermarks = ReadWatermarks(feed: date(100), global: date(200))

    #expect(ReadState.coveringWatermark(coverageDate: date(50), watermarks: watermarks) == date(200))
    #expect(ReadState.coveringWatermark(coverageDate: date(150), watermarks: watermarks) == date(200))
    #expect(ReadState.coveringWatermark(coverageDate: date(250), watermarks: watermarks) == nil)

    // Unread at 150 beats feed watermark (100) but not the global one (200).
    let state = ItemState(itemID: "x", isRead: false, readChangedAt: date(150))
    #expect(ReadState.isRead(coverageDate: date(50), state: state, watermarks: watermarks))
    #expect(!ReadState.isRead(coverageDate: date(50), state: state, watermarks: ReadWatermarks(feed: date(100), global: nil)))

    // Public entry takes Settings, so the global watermark comes from the row, not a loose Date?.
    let feed = Feed(normalizedURL: "https://a.example/feed", markAllReadBefore: date(100))
    let item = Item(id: "x", published: date(50), firstSeenAt: date(50), feed: feed)
    let settings = Settings(globalMarkAllReadBefore: date(200))
    #expect(ReadState.isRead(item, state: state, settings: settings))
    #expect(!ReadState.isRead(item, state: state, settings: nil))
  }

  // MARK: - Background (@ModelActor) access

  @Test
  func unreadCountCallableFromModelActor() async throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let context = ModelContext(container)
    let feed = insertFeed("https://a.example/feed", in: context)
    insertItem("a|1", published: date(1), feed: feed, in: context)
    insertItem("a|2", firstSeenAt: date(2), feed: feed, in: context)
    insertItem("a|3", published: date(9_000), firstSeenAt: date(3), feed: feed, in: context)
    try context.save()

    let reader = BackgroundUnreadReader(modelContainer: container)
    #expect(try await reader.unreadCount() == 3)
    #expect(try await reader.unreadCount(feedURL: "https://a.example/feed") == 3)
    #expect(try await reader.hasSettingsRow() == false)

    #expect(try await reader.markAllReadGlobally(at: date(100)) == date(100))
    #expect(try await reader.unreadCount() == 0)
    #expect(try await reader.unreadCount(feedURL: "https://a.example/feed") == 0)
    #expect(try await reader.hasSettingsRow())
  }

  // MARK: - Across devices (simulated)

  @Test
  func secondDeviceAppliesRemoteWatermarksThroughAdvance() throws {
    let url = "https://a.example/feed"

    // Device A: existing items (including undated and future-dated), mark all read.
    let deviceA = try makeContext()
    let feedA = insertFeed(url, in: deviceA)
    let itemA = insertItem("a|1", published: date(10), feed: feedA, in: deviceA)
    insertItem("a|undated", firstSeenAt: date(20), feed: feedA, in: deviceA)
    insertItem("a|future", published: date(9_000), firstSeenAt: date(30), feed: feedA, in: deviceA)
    let settingsA = try SyncStoreSchema.settings(in: deviceA)
    feedA.advanceMarkAllRead(to: date(100))
    settingsA.advanceGlobalMarkAllRead(to: date(80))
    try deviceA.save()
    #expect(try isRead(itemA, in: deviceA))
    #expect(try UnreadQueries.unreadCount(in: deviceA) == 0)
    #expect(try itemStateCount(deviceA) == 0)

    // Device B: separate container with its own, newer local watermark (120) for the feed.
    let deviceB = try makeContext()
    let feedB = insertFeed(url, in: deviceB)
    feedB.advanceMarkAllRead(to: date(120))
    let settingsB = try SyncStoreSchema.settings(in: deviceB)

    // Merge synced watermarks through the grow-only API (max-register), not by assignment.
    let remoteFeedWM = try #require(feedA.markAllReadBefore)
    let remoteGlobalWM = try #require(settingsA.globalMarkAllReadBefore)
    #expect(feedB.advanceMarkAllRead(to: remoteFeedWM) == date(120))  // stale remote doesn't regress
    #expect(settingsB.advanceGlobalMarkAllRead(to: remoteGlobalWM) == date(80))
    // A duplicate or out-of-order redelivery is a no-op.
    #expect(settingsB.advanceGlobalMarkAllRead(to: date(40)) == date(80))

    // Items fetched independently on B after the watermarks arrived (local firstSeenAt 130).
    let seenOnB = date(130)
    let mirrored = insertItem("a|1", published: date(10), firstSeenAt: seenOnB, feed: feedB, in: deviceB)
    let arrivedCovered = insertItem("a|2", published: date(90), firstSeenAt: seenOnB, feed: feedB, in: deviceB)
    let arrivedFresh = insertItem("a|3", published: date(125), firstSeenAt: seenOnB, feed: feedB, in: deviceB)
    // Undated on A before T, but first seen on B after T: unread on B (device-local firstSeenAt).
    let undatedOnB = insertItem("a|undated", firstSeenAt: seenOnB, feed: feedB, in: deviceB)
    let otherFeed = insertFeed("https://b.example/feed", in: deviceB)
    let otherCovered = insertItem("b|1", published: date(70), firstSeenAt: seenOnB, feed: otherFeed, in: deviceB)
    let otherFresh = insertItem("b|2", published: date(85), firstSeenAt: seenOnB, feed: otherFeed, in: deviceB)
    try deviceB.save()

    #expect(try itemStateCount(deviceB) == 0)
    #expect(try isRead(mirrored, in: deviceB) == isRead(itemA, in: deviceA))
    #expect(try isRead(mirrored, in: deviceB))
    #expect(try isRead(arrivedCovered, in: deviceB))
    #expect(try !isRead(arrivedFresh, in: deviceB))
    #expect(try !isRead(undatedOnB, in: deviceB))
    #expect(try isRead(otherCovered, in: deviceB))   // global watermark 80
    #expect(try !isRead(otherFresh, in: deviceB))
    #expect(try UnreadQueries.unreadCount(in: feedB, context: deviceB) == 2)
    #expect(Set(try UnreadQueries.unreadItems(in: deviceB).map(\.id)) == ["a|3", "a|undated", "b|2"])

    // A later remote watermark advances B.
    #expect(feedB.advanceMarkAllRead(to: date(200)) == date(200))
    #expect(try UnreadQueries.unreadCount(in: feedB, context: deviceB) == 0)
  }

  // MARK: - Pure filter

  @Test
  func pureFilterRespectsWatermarksAndStates() throws {
    let feed = Feed(normalizedURL: "https://a.example/feed", markAllReadBefore: date(100))
    let arrival = date(110)
    let items = [
      Item(id: "1", published: date(50), firstSeenAt: arrival, feed: feed),
      Item(id: "2", published: date(150), firstSeenAt: arrival, feed: feed),
      Item(id: "3", published: date(60), firstSeenAt: arrival, feed: feed),
      Item(id: "4", published: date(160), firstSeenAt: arrival, feed: feed),
    ]
    let unreadAgain = ItemState(itemID: "3", isRead: false, readChangedAt: date(120))
    let readExplicit = ItemState(itemID: "4", isRead: true, readChangedAt: date(170))

    let unread = UnreadQueries.unreadItems(
      items,
      statesByItemID: ["3": unreadAgain, "4": readExplicit],
      settings: nil
    )
    #expect(unread.map(\.id) == ["2", "3"])

    let unreadWithGlobal = UnreadQueries.unreadItems(
      items,
      statesByItemID: ["3": unreadAgain, "4": readExplicit],
      settings: Settings(globalMarkAllReadBefore: date(155))
    )
    #expect(unreadWithGlobal.isEmpty)
  }
}
