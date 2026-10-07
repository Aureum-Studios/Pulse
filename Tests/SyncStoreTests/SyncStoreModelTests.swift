import Foundation
import SwiftData
import Testing
@testable import SyncStore

@MainActor
struct SyncStoreModelTests {
  private func makeContext() throws -> ModelContext {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    return ModelContext(container)
  }

  // MARK: - Folder ↔ Feed M2M

  @Test
  func folderFeedManyToMany_deletingFolderLeavesFeedSubscribed() throws {
    let context = try makeContext()

    let feed = Feed(
      normalizedURL: "https://example.com/feed.xml",
      title: "Example",
      format: .rss
    )
    let news = Folder(name: "News", sortOrder: 0)
    let tech = Folder(name: "Tech", sortOrder: 1)

    news.feeds.append(feed)
    tech.feeds.append(feed)
    context.insert(feed)
    context.insert(news)
    context.insert(tech)
    try context.save()

    #expect(feed.folders.count == 2)
    #expect(news.feeds.contains(where: { $0.normalizedURL == feed.normalizedURL }))
    #expect(tech.feeds.contains(where: { $0.normalizedURL == feed.normalizedURL }))

    context.delete(news)
    try context.save()

    let remainingFolders = try context.fetch(FetchDescriptor<Folder>())
    let remainingFeeds = try context.fetch(FetchDescriptor<Feed>())

    #expect(remainingFolders.map(\.name) == ["Tech"])
    #expect(remainingFeeds.count == 1)
    #expect(remainingFeeds[0].normalizedURL == "https://example.com/feed.xml")
    #expect(remainingFeeds[0].folders.map(\.name) == ["Tech"])
    #expect(tech.feeds.count == 1)
  }

  // MARK: - Item + ItemState

  @Test
  func itemAndSeparateItemState_flagsAndTimestamps() throws {
    let context = try makeContext()
    let feed = Feed(normalizedURL: "https://example.com/feed.xml", title: "Example")
    let item = Item(
      id: "https://example.com/feed.xml|guid-1",
      title: "Hello",
      link: "https://example.com/hello",
      author: "Ada",
      summary: "Summary",
      contentHTML: "<p>Hello</p>",
      retentionStatus: .full,
      feed: feed
    )
    context.insert(feed)
    context.insert(item)

    let state = ItemState(itemID: item.id)
    let readAt = Date(timeIntervalSince1970: 1_700_000_000)
    let starredAt = Date(timeIntervalSince1970: 1_700_000_100)
    let savedAt = Date(timeIntervalSince1970: 1_700_000_200)
    let hiddenAt = Date(timeIntervalSince1970: 1_700_000_300)

    state.markRead(at: readAt)
    state.markStarred(at: starredAt)
    state.markSavedForLater(at: savedAt)
    state.markHidden(at: hiddenAt)
    context.insert(state)
    try context.save()

    let fetchedItems = try context.fetch(FetchDescriptor<Item>())
    let fetchedStates = try context.fetch(FetchDescriptor<ItemState>())

    #expect(fetchedItems.count == 1)
    #expect(fetchedStates.count == 1)
    #expect(fetchedStates[0].itemID == fetchedItems[0].id)
    #expect(fetchedStates[0].isRead)
    #expect(fetchedStates[0].readChangedAt == readAt)
    #expect(fetchedStates[0].isStarred)
    #expect(fetchedStates[0].starredChangedAt == starredAt)
    #expect(fetchedStates[0].isSavedForLater)
    #expect(fetchedStates[0].savedForLaterChangedAt == savedAt)
    #expect(fetchedStates[0].isHidden)
    #expect(fetchedStates[0].hiddenChangedAt == hiddenAt)

    // Item content is independent of state — no state fields on Item.
    #expect(fetchedItems[0].title == "Hello")
    #expect(fetchedItems[0].contentHTML == "<p>Hello</p>")
  }

  // MARK: - Settings

  @Test
  func settingsDefaultsAndUpdate() throws {
    let context = try makeContext()
    let settings = try SyncStoreSchema.settings(in: context)
    try context.save()

    #expect(settings.id == Settings.singletonID)
    #expect(settings.refreshIntervalSeconds == Settings.defaultRefreshIntervalSeconds)
    #expect(settings.textSize == Settings.defaultTextSize)
    #expect(settings.showUnreadBadge == Settings.defaultShowUnreadBadge)
    #expect(settings.todaySectioningMode == .time)

    settings.refreshIntervalSeconds = 900
    settings.textSize = 1.25
    settings.showUnreadBadge = false
    settings.todaySectioningMode = .both
    try context.save()

    let again = try SyncStoreSchema.settings(in: context)
    #expect(again === settings)
    #expect(again.refreshIntervalSeconds == 900)
    #expect(again.textSize == 1.25)
    #expect(again.showUnreadBadge == false)
    #expect(again.todaySectioningMode == .both)

    let fetched = try context.fetch(FetchDescriptor<Settings>())
    #expect(fetched.count == 1)
    #expect(fetched[0].id == Settings.singletonID)
  }

  @Test
  func settingsFactoryIsIdempotent_andUniqueIdPreventsDuplicateRows() throws {
    let context = try makeContext()
    let first = try SyncStoreSchema.settings(in: context)
    first.refreshIntervalSeconds = 42
    let second = try SyncStoreSchema.settings(in: context)
    #expect(first === second)
    try context.save()

    // Factory path never creates a second row.
    #expect(try context.fetch(FetchDescriptor<Settings>()).count == 1)

    // A second insert with the same unique id must not leave two rows after save.
    // SwiftData may throw or coalesce; either way the unique invariant holds.
    let duplicate = Settings(id: Settings.singletonID, refreshIntervalSeconds: 999)
    context.insert(duplicate)
    do {
      try context.save()
    } catch {
      // Uniqueness violation rejected — singleton still the only row.
    }

    let singletonID = Settings.singletonID
    let matching = try context.fetch(
      FetchDescriptor<Settings>(predicate: #Predicate { $0.id == singletonID })
    )
    #expect(matching.count == 1)
    #expect(matching[0].id == Settings.singletonID)

    // Factory still returns a single shared row after the duplicate attempt.
    let again = try SyncStoreSchema.settings(in: context)
    #expect(again.id == Settings.singletonID)
    #expect(try context.fetch(FetchDescriptor<Settings>()).count == 1)
  }

  // MARK: - Retention

  @Test
  func itemRetentionStatusRoundTrip() throws {
    let context = try makeContext()
    let full = Item(id: "feed|full", retentionStatus: .full)
    let reference = Item(id: "feed|ref", retentionStatus: .referenceOnly)
    context.insert(full)
    context.insert(reference)
    try context.save()

    let items = try context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.id)]))
    #expect(items.map(\.retentionStatus) == [.full, .referenceOnly])
  }

  // MARK: - Feed validators / health

  @Test
  func feedValidatorsLastSuccessAndHealthRoundTrip() throws {
    let context = try makeContext()
    let lastSuccess = Date(timeIntervalSince1970: 1_700_001_000)
    let feed = Feed(
      normalizedURL: "https://example.com/atom.xml",
      title: "Atom Feed",
      customTitle: "My Atom",
      siteURL: "https://example.com",
      iconURL: "https://example.com/icon.png",
      format: .atom,
      etag: "\"abc123\"",
      lastModified: "Wed, 07 Oct 2026 15:00:00 GMT",
      lastSuccessfulFetch: lastSuccess,
      health: .degraded
    )
    context.insert(feed)
    try context.save()

    let fetched = try context.fetch(FetchDescriptor<Feed>())
    #expect(fetched.count == 1)
    let f = fetched[0]
    #expect(f.normalizedURL == "https://example.com/atom.xml")
    #expect(f.title == "Atom Feed")
    #expect(f.customTitle == "My Atom")
    #expect(f.siteURL == "https://example.com")
    #expect(f.iconURL == "https://example.com/icon.png")
    #expect(f.format == .atom)
    #expect(f.etag == "\"abc123\"")
    #expect(f.lastModified == "Wed, 07 Oct 2026 15:00:00 GMT")
    #expect(f.lastSuccessfulFetch == lastSuccess)
    #expect(f.health == .degraded)

    f.health = .failing
    f.format = .json
    try context.save()

    let again = try context.fetch(FetchDescriptor<Feed>())
    #expect(again[0].health == .failing)
    #expect(again[0].format == .json)
  }
}
