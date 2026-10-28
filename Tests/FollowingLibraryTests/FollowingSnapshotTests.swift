import Following
import Foundation
import SwiftData
import SyncStore
import Testing
@testable import FollowingLibrary

/// Store → tiles (AUR-49 story 52): unread counts follow `ReadState` exactly.
@MainActor
struct FollowingSnapshotTests {
  let container: ModelContainer
  var context: ModelContext { container.mainContext }
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
  }

  private func all() throws -> (feeds: [Feed], states: [ItemState], settings: Settings?) {
    (try context.fetch(FetchDescriptor<Feed>()), try context.fetch(FetchDescriptor<ItemState>()),
     try SyncStoreSchema.existingSettings(in: context))
  }

  @Test func eachFeedIsATileWithItsUnreadCount() throws {
    let a = Feed(normalizedURL: "https://a.example/feed", title: "Alpha")
    let b = Feed(normalizedURL: "https://b.example/feed", title: nil, customTitle: "My B")
    context.insert(a)
    context.insert(b)
    for i in 0..<3 { context.insert(Item(id: "a\(i)", published: t0, firstSeenAt: t0, feed: a)) }
    context.insert(Item(id: "b0", published: t0, firstSeenAt: t0, feed: b))
    let read = ItemState(itemID: "a0")
    read.markRead(at: t0)
    let hidden = ItemState(itemID: "a1")
    hidden.markHidden(at: t0)
    context.insert(read)
    context.insert(hidden)
    try context.save()

    let (feeds, states, settings) = try all()
    let tiles = FollowingSnapshot.feeds(feeds, states: states, settings: settings)
    let byID = Dictionary(uniqueKeysWithValues: tiles.map { ($0.id, $0) })
    #expect(byID["https://a.example/feed"]?.unreadCount == 1, "read and hidden items don't count")
    #expect(byID["https://a.example/feed"]?.title == "Alpha")
    #expect(byID["https://b.example/feed"]?.unreadCount == 1)
    #expect(byID["https://b.example/feed"]?.title == "My B", "the local rename wins")
  }

  @Test func aMarkAllReadWatermarkZeroesTheCount() throws {
    let a = Feed(normalizedURL: "https://a.example/feed", title: "Alpha")
    context.insert(a)
    context.insert(Item(id: "a0", published: t0, firstSeenAt: t0, feed: a))
    a.advanceMarkAllRead(to: t0.addingTimeInterval(60))
    try context.save()
    let (feeds, states, settings) = try all()
    #expect(FollowingSnapshot.feeds(feeds, states: states, settings: settings).first?.unreadCount == 0)
  }

  @Test func foldersIconSiteAndLastUpdateComeThrough() throws {
    let a = Feed(
      normalizedURL: "https://a.example/feed", title: "Alpha", siteURL: "https://a.example/",
      iconURL: "javascript:alert(1)", lastSuccessfulFetch: t0)
    let folder = Folder(id: "f1", name: "Tech")
    context.insert(a)
    context.insert(folder)
    folder.feeds.append(a)
    try context.save()
    let (feeds, states, settings) = try all()
    let tile = try #require(FollowingSnapshot.feeds(feeds, states: states, settings: settings).first)
    #expect(tile.folderIDs == ["f1"])
    #expect(tile.siteURL == URL(string: "https://a.example/"))
    #expect(tile.iconURL == nil, "only web addresses load")
    #expect(tile.lastSuccessfulUpdate == t0)
  }
}
