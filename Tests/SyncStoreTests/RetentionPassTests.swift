import Foundation
import SwiftData
import Testing
@testable import SyncStore

@MainActor
struct RetentionPassTests {
  private let now = Date(timeIntervalSince1970: 1_790_000_000)
  private let day: TimeInterval = 24 * 3600

  private func makeContext() throws -> ModelContext {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    return ModelContext(container)
  }

  @discardableResult
  private func insertItem(
    _ id: String,
    ageDays: Double?,
    feed: Feed,
    in context: ModelContext,
    useUpdatedOnly: Bool = false
  ) -> Item {
    let date = ageDays.map { now.addingTimeInterval(-$0 * day) }
    let item = Item(
      id: id,
      title: "Title \(id)",
      link: "https://example.com/\(id)",
      author: "Ada",
      published: useUpdatedOnly ? nil : date,
      updatedAt: useUpdatedOnly ? date : nil,
      summary: "Short summary \(id)",
      contentHTML: "<p>Full body for \(id)</p>",
      imageURL: "https://example.com/\(id).png",
      retentionStatus: .full,
      feed: feed
    )
    context.insert(item)
    return item
  }

  private func makeFeed(in context: ModelContext) -> Feed {
    let feed = Feed(normalizedURL: "https://example.com/feed.xml", title: "Example")
    context.insert(feed)
    return feed
  }

  private func expectReferenceOnly(_ item: Item, id: String, feed: Feed) {
    #expect(item.retentionStatus == .referenceOnly)
    #expect(item.contentHTML == nil)
    #expect(item.imageURL == nil)
    #expect(item.id == id)
    #expect(item.title == "Title \(id)")
    #expect(item.link == "https://example.com/\(id)")
    #expect(item.author == "Ada")
    #expect(item.summary == "Short summary \(id)")
    #expect(item.feed?.normalizedURL == feed.normalizedURL)
  }

  // Age basis relies on both dates surviving a save (regression: `updated` attribute name; persisted as `updatedAt`).
  @Test
  func itemDatesRoundTripThroughSave() throws {
    let context = try makeContext()
    let updated = now.addingTimeInterval(-3 * day)
    let withUpdated = Item(id: "u", updatedAt: updated)
    let undated = Item(id: "n")
    context.insert(withUpdated)
    context.insert(undated)
    try context.save()

    #expect(withUpdated.published == nil)
    #expect(withUpdated.updatedAt == updated)
    #expect(undated.published == nil)
    #expect(undated.updatedAt == nil)
  }

  // (1)
  @Test
  func itemUnder30DaysStaysFull() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let fresh = insertItem("fresh", ageDays: 29.9, feed: feed, in: context)
    let boundary = insertItem("boundary", ageDays: 30, feed: feed, in: context)
    try context.save()

    let result = try ContentRetention.run(in: context, now: now)

    #expect(result.demotedItemIDs.isEmpty)
    #expect(fresh.retentionStatus == .full)
    #expect(fresh.contentHTML != nil)
    #expect(boundary.retentionStatus == .full)
  }

  // (2)
  @Test
  func itemOver30DaysBecomesReferenceOnlyAndContentCleared() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let old = insertItem("old", ageDays: 31, feed: feed, in: context)
    let oldUpdated = insertItem("old-updated", ageDays: 45, feed: feed, in: context, useUpdatedOnly: true)
    let undated = insertItem("undated", ageDays: nil, feed: feed, in: context)
    try context.save()

    let result = try ContentRetention.run(in: context, now: now)

    #expect(Set(result.demotedItemIDs) == ["old", "old-updated"])
    expectReferenceOnly(old, id: "old", feed: feed)
    #expect(old.published == now.addingTimeInterval(-31 * day))
    expectReferenceOnly(oldUpdated, id: "old-updated", feed: feed)
    #expect(oldUpdated.updatedAt == now.addingTimeInterval(-45 * day))
    // No date → conservatively treated as not expired.
    #expect(undated.retentionStatus == .full)
    #expect(try context.fetch(FetchDescriptor<Item>()).count == 3)
  }

  // (3)
  @Test
  func starredAndSavedOver30DaysStayFullWithoutPressure() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let starred = insertItem("starred", ageDays: 90, feed: feed, in: context)
    let saved = insertItem("saved", ageDays: 90, feed: feed, in: context)
    let plain = insertItem("plain", ageDays: 90, feed: feed, in: context)
    context.insert(ItemState(itemID: "starred", isStarred: true))
    context.insert(ItemState(itemID: "saved", isSavedForLater: true))
    context.insert(ItemState(itemID: "plain", isRead: true))
    try context.save()

    let result = try ContentRetention.run(in: context, now: now)

    #expect(result.demotedItemIDs == ["plain"])
    #expect(starred.retentionStatus == .full)
    #expect(starred.contentHTML != nil)
    #expect(saved.retentionStatus == .full)
    #expect(saved.imageURL != nil)
    expectReferenceOnly(plain, id: "plain", feed: feed)
  }

  // (4)
  @Test
  func storagePressureDemotesStarredAndSavedButKeepsItemState() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let starred = insertItem("starred", ageDays: 90, feed: feed, in: context)
    let saved = insertItem("saved", ageDays: 90, feed: feed, in: context)
    let freshStarred = insertItem("fresh-starred", ageDays: 1, feed: feed, in: context)
    let starredAt = now.addingTimeInterval(-60 * day)
    context.insert(ItemState(itemID: "starred", isStarred: true, starredChangedAt: starredAt))
    context.insert(ItemState(itemID: "saved", isSavedForLater: true))
    context.insert(ItemState(itemID: "fresh-starred", isStarred: true))
    try context.save()

    let result = try ContentRetention.run(in: context, now: now, storagePressure: true)

    #expect(Set(result.demotedItemIDs) == ["starred", "saved"])
    expectReferenceOnly(starred, id: "starred", feed: feed)
    expectReferenceOnly(saved, id: "saved", feed: feed)
    #expect(freshStarred.retentionStatus == .full)

    let states = try context.fetch(FetchDescriptor<ItemState>(sortBy: [SortDescriptor(\.itemID)]))
    #expect(states.map(\.itemID) == ["fresh-starred", "saved", "starred"])
    #expect(states[1].isSavedForLater)
    #expect(states[2].isStarred)
    #expect(states[2].starredChangedAt == starredAt)
    #expect(try context.fetch(FetchDescriptor<Item>()).count == 3)
  }

  // (5)
  @Test
  func retentionPassIsIdempotent() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    insertItem("old", ageDays: 40, feed: feed, in: context)
    insertItem("fresh", ageDays: 2, feed: feed, in: context)
    try context.save()

    let first = try ContentRetention.run(in: context, now: now)
    let snapshot = try context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)]))
      .map { [$0.id, $0.retentionRaw, $0.contentHTML ?? "-", $0.imageURL ?? "-"] }

    let second = try ContentRetention.run(in: context, now: now)
    let after = try context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)]))
      .map { [$0.id, $0.retentionRaw, $0.contentHTML ?? "-", $0.imageURL ?? "-"] }

    #expect(first.demotedItemIDs == ["old"])
    #expect(second.demotedItemIDs.isEmpty)
    #expect(after == snapshot)
  }

  // (6)
  @Test
  func clearCacheNeverDeletesFeedsFoldersOrItemStates() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let folder = Folder(name: "News")
    folder.feeds.append(feed)
    context.insert(folder)
    let fresh = insertItem("fresh", ageDays: 1, feed: feed, in: context)
    let starred = insertItem("starred", ageDays: 1, feed: feed, in: context)
    context.insert(ItemState(itemID: "fresh", isRead: true))
    context.insert(ItemState(itemID: "starred", isStarred: true))
    try context.save()

    let result = try ContentRetention.clearCache(in: context)

    // Clear cache ignores age; starred/saved stay exempt without pressure.
    #expect(result.demotedItemIDs == ["fresh"])
    expectReferenceOnly(fresh, id: "fresh", feed: feed)
    #expect(starred.retentionStatus == .full)

    #expect(try context.fetch(FetchDescriptor<Feed>()).count == 1)
    #expect(try context.fetch(FetchDescriptor<Folder>()).map(\.name) == ["News"])
    #expect(folder.feeds.count == 1)
    let states = try context.fetch(FetchDescriptor<ItemState>(sortBy: [SortDescriptor(\.itemID)]))
    #expect(states.map(\.itemID) == ["fresh", "starred"])
    #expect(states[0].isRead)
    #expect(states[1].isStarred)
    #expect(try context.fetch(FetchDescriptor<Item>()).count == 2)

    // With pressure, exempt items are also stripped — state still untouched.
    let pressured = try ContentRetention.clearCache(in: context, storagePressure: true)
    #expect(pressured.demotedItemIDs == ["starred"])
    expectReferenceOnly(starred, id: "starred", feed: feed)
    #expect(try context.fetch(FetchDescriptor<ItemState>()).count == 2)
    #expect(try context.fetch(FetchDescriptor<Feed>()).count == 1)
    #expect(try context.fetch(FetchDescriptor<Folder>()).count == 1)
  }

  // (7)
  @Test
  func cacheSizeReflectsFullContentAndDropsAfterPurge() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == 0)

    let old = insertItem("old", ageDays: 40, feed: feed, in: context)
    let fresh = insertItem("fresh", ageDays: 1, feed: feed, in: context)
    try context.save()

    func bytes(_ item: Item) -> Int {
      (item.contentHTML?.utf8.count ?? 0) + (item.imageURL?.utf8.count ?? 0)
    }
    let freshBytes = bytes(fresh)
    let expectedBefore = bytes(old) + freshBytes
    #expect(expectedBefore > 0)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == expectedBefore)

    try ContentRetention.run(in: context, now: now)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == freshBytes)

    try ContentRetention.clearCache(in: context)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == 0)
  }

  // (7b) After a non-pressure clear, only exempt items' content remains counted.
  @Test
  func cacheBytesAfterClearEqualExemptRemainder() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    insertItem("plain", ageDays: 1, feed: feed, in: context)
    let starred = insertItem("starred", ageDays: 1, feed: feed, in: context)
    let saved = insertItem("saved", ageDays: 90, feed: feed, in: context)
    context.insert(ItemState(itemID: "starred", isStarred: true))
    context.insert(ItemState(itemID: "saved", isSavedForLater: true))
    try context.save()

    try ContentRetention.clearCache(in: context)
    #expect(
      try ContentRetention.approximateCacheBytes(in: context)
        == starred.reclaimableBytes + saved.reclaimableBytes
    )
    #expect(starred.reclaimableBytes > 0)
  }

  // (8) `published ?? updatedAt`: when both are set, `published` always wins.
  @Test
  func publishedTakesPrecedenceOverUpdatedAt() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let recentPublished = Item(
      id: "recent-published",
      published: now.addingTimeInterval(-1 * day),
      updatedAt: now.addingTimeInterval(-90 * day),
      contentHTML: "<p>a</p>",
      feed: feed
    )
    let oldPublished = Item(
      id: "old-published",
      published: now.addingTimeInterval(-90 * day),
      updatedAt: now.addingTimeInterval(-1 * day),
      contentHTML: "<p>b</p>",
      feed: feed
    )
    context.insert(recentPublished)
    context.insert(oldPublished)
    try context.save()

    let result = try ContentRetention.run(in: context, now: now)

    #expect(result.demotedItemIDs == ["old-published"])
    #expect(recentPublished.retentionStatus == .full)
    #expect(recentPublished.contentHTML == "<p>a</p>")
    #expect(oldPublished.retentionStatus == .referenceOnly)
    #expect(oldPublished.contentHTML == nil)
  }

  // (9) A reference-only row that regained content is reclaimed by clearCache and run.
  @Test
  func referenceOnlyRowThatRegainedContentIsCleared() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    // Demoted, then content re-stored (e.g. re-fetch) via the encapsulated writer.
    let regained = insertItem("regained", ageDays: 1, feed: feed, in: context)
    regained.demoteToReferenceOnly()
    regained.storeFullContent(html: "<p>again</p>", imageURL: "https://example.com/again.png")
    #expect(regained.retentionStatus == .full)
    // Stale status: content present but still marked reference-only.
    let stale = Item(
      id: "stale",
      published: now.addingTimeInterval(-90 * day),
      contentHTML: "<p>stale</p>",
      retentionStatus: .referenceOnly,
      feed: feed
    )
    context.insert(stale)
    try context.save()
    #expect(
      try ContentRetention.approximateCacheBytes(in: context)
        == regained.reclaimableBytes + stale.reclaimableBytes
    )

    // run: expired stale row is demoted despite `.referenceOnly`; fresh regained stays.
    let ran = try ContentRetention.run(in: context, now: now)
    #expect(ran.demotedItemIDs == ["stale"])
    #expect(stale.contentHTML == nil)
    #expect(stale.retentionStatus == .referenceOnly)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == regained.reclaimableBytes)

    // clearCache: regained content is stripped regardless of age.
    let cleared = try ContentRetention.clearCache(in: context)
    #expect(cleared.demotedItemIDs == ["regained"])
    #expect(regained.contentHTML == nil)
    #expect(regained.imageURL == nil)
    #expect(regained.retentionStatus == .referenceOnly)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == 0)
  }

  // (10) Unknown `retentionRaw` (getter reads as `.full`) is still demoted when expired.
  @Test
  func unknownRetentionRawWithOldDateAndContentIsDemoted() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let legacyOld = insertItem("legacy-old", ageDays: 90, feed: feed, in: context)
    let legacyFresh = insertItem("legacy-fresh", ageDays: 1, feed: feed, in: context)
    legacyOld.retentionRaw = "legacy"
    legacyFresh.retentionRaw = "legacy"
    try context.save()
    #expect(legacyOld.retentionStatus == .full)

    let result = try ContentRetention.run(in: context, now: now)

    #expect(result.demotedItemIDs == ["legacy-old"])
    expectReferenceOnly(legacyOld, id: "legacy-old", feed: feed)
    #expect(legacyOld.retentionRaw == ContentRetentionStatus.referenceOnly.rawValue)
    #expect(legacyFresh.retentionRaw == "legacy")
    #expect(legacyFresh.contentHTML != nil)
  }

  // (11) Demotion bounds the summary; oversized summary bytes count as reclaimable.
  @Test
  func demotionTruncatesSummaryToBound() throws {
    let context = try makeContext()
    let feed = makeFeed(in: context)
    let max = ContentRetention.referenceSummaryMaxLength
    // Multi-byte characters so character count != UTF-8 byte count.
    let longSummary = String(repeating: "é", count: max + 250)
    let html = "<p>body</p>"
    let item = Item(
      id: "long",
      published: now.addingTimeInterval(-90 * day),
      summary: longSummary,
      contentHTML: html,
      feed: feed
    )
    context.insert(item)
    try context.save()

    let overflow = longSummary.utf8.count - String(longSummary.prefix(max)).utf8.count
    #expect(overflow == 250 * 2)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == html.utf8.count + overflow)

    let result = try ContentRetention.run(in: context, now: now)

    #expect(result.demotedItemIDs == ["long"])
    #expect(item.summary?.count == max)
    #expect(item.summary == String(longSummary.prefix(max)))
    #expect(item.retentionStatus == .referenceOnly)
    #expect(try ContentRetention.approximateCacheBytes(in: context) == 0)
    // Idempotent: bounded summary is not touched again.
    #expect(try ContentRetention.run(in: context, now: now).demotedItemIDs.isEmpty)
  }

  @Test
  func isExpiredUsesPublishedThenUpdatedAt() {
    let old = now.addingTimeInterval(-31 * day)
    let fresh = now.addingTimeInterval(-1 * day)
    #expect(ContentRetention.isExpired(published: old, updatedAt: fresh, now: now))
    #expect(!ContentRetention.isExpired(published: fresh, updatedAt: old, now: now))
    #expect(ContentRetention.isExpired(published: nil, updatedAt: old, now: now))
    #expect(!ContentRetention.isExpired(published: nil, updatedAt: nil, now: now))
    #expect(!ContentRetention.isExpired(published: now.addingTimeInterval(-30 * day), updatedAt: nil, now: now))
  }
}
