import Foundation
import SwiftData
import SyncStore
import Testing
import TodayComposer
@testable import SyncStoreToday

// Apple platforms only (SwiftData). AUR-55: Today's inputs read from SyncStore rows, so the widget
// snapshot is composed from what refresh wrote, with read state and settings applied.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
private func makeContainer() throws -> ModelContainer {
  try SyncStoreSchema.makeModelContainer(inMemory: true)
}

@MainActor
struct SyncStoreTodayLibraryTests {
  @Test func mapsFeedsFoldersAndItems() async throws {
    let container = try makeContainer()
    let context = container.mainContext
    let feed = Feed(normalizedURL: "https://a.example/feed", title: "Feed A", customTitle: "  Mine  ")
    let plain = Feed(normalizedURL: "https://b.example/feed", title: "Feed B", customTitle: "   ")
    let later = Folder(id: "f-later", name: "Later", sortOrder: 2)
    let first = Folder(id: "f-first", name: "First", sortOrder: 1)
    context.insert(feed)
    context.insert(plain)
    context.insert(later)
    context.insert(first)
    feed.folders = [later, first]
    context.insert(Item(
      id: "a1", title: "One", published: t0.addingTimeInterval(-60), summary: "S",
      imageURL: "https://img.example/1.jpg", firstSeenAt: t0, feed: feed))
    try context.save()

    let library = try await SyncStoreTodayLibrary(modelContainer: container)
      .todayLibrary(itemsSeenSince: t0.addingTimeInterval(-3600))

    let feeds = library.feeds.sorted { $0.id < $1.id }
    #expect(feeds == [
      TodayFeed(id: "https://a.example/feed", title: "Mine", folderID: "f-first"),
      TodayFeed(id: "https://b.example/feed", title: "Feed B", folderID: nil),
    ])
    #expect(Set(library.folders.map(\.id)) == ["f-first", "f-later"])
    #expect(library.items == [TodayItem(
      id: "a1", feedID: "https://a.example/feed", title: "One", summary: "S",
      published: t0.addingTimeInterval(-60), firstSeenAt: t0, imageURL: "https://img.example/1.jpg",
      isUnread: true)])
  }

  @Test func appliesReadStateWatermarksAndDropsHiddenItems() async throws {
    let container = try makeContainer()
    let context = container.mainContext
    let feed = Feed(normalizedURL: "https://a.example/feed")
    context.insert(feed)
    for id in ["unread", "read", "hidden", "watermarked"] {
      context.insert(Item(id: id, published: t0, firstSeenAt: t0, feed: feed))
    }
    context.insert(ItemState(itemID: "read", isRead: true, readChangedAt: t0))
    context.insert(ItemState(itemID: "hidden", isHidden: true, hiddenChangedAt: t0))
    try context.save()

    var library = try await SyncStoreTodayLibrary(modelContainer: container)
      .todayLibrary(itemsSeenSince: t0.addingTimeInterval(-1))
    #expect(Dictionary(uniqueKeysWithValues: library.items.map { ($0.id, $0.isUnread) })
      == ["unread": true, "read": false, "watermarked": true])

    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: t0.addingTimeInterval(1))
    try context.save()
    library = try await SyncStoreTodayLibrary(modelContainer: container)
      .todayLibrary(itemsSeenSince: t0.addingTimeInterval(-1))
    #expect(library.items.filter(\.isUnread).isEmpty)
  }

  @Test func leavesOutItemsFirstSeenBeforeTheCutoff() async throws {
    let container = try makeContainer()
    let context = container.mainContext
    let feed = Feed(normalizedURL: "https://a.example/feed")
    context.insert(feed)
    context.insert(Item(id: "old", firstSeenAt: t0.addingTimeInterval(-7200), feed: feed))
    context.insert(Item(id: "edge", firstSeenAt: t0.addingTimeInterval(-3600), feed: feed))
    context.insert(Item(id: "new", firstSeenAt: t0, feed: feed))
    try context.save()
    let library = try await SyncStoreTodayLibrary(modelContainer: container)
      .todayLibrary(itemsSeenSince: t0.addingTimeInterval(-3600))
    #expect(Set(library.items.map(\.id)) == ["edge", "new"])
  }

  @Test func settingsFollowTheStoredSectioningOrDefaults() async throws {
    let container = try makeContainer()
    let reader = SyncStoreTodayLibrary(modelContainer: container)
    #expect(try await reader.todaySettings() == TodaySettings())
    try SyncStoreSchema.settings(in: container.mainContext).todaySectioningMode = .both
    try container.mainContext.save()
    #expect(try await reader.todaySettings() == TodaySettings(sectioning: .both))
  }

  /// SyncStore's and TodayComposer's sectioning raw values must stay in step for the mapping.
  @Test func everySectioningModeMaps() {
    for mode in TodaySectioningMode.allCases {
      #expect(TodaySectioning(rawValue: mode.rawValue) != nil)
    }
  }
}
