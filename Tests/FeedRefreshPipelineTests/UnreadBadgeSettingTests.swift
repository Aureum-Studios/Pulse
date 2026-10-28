import Foundation
import SwiftData
import SyncStore
import Testing
@testable import FeedRefreshPipeline

// Apple platforms only (SwiftData). AUR-52: the Settings badge toggle and list edits update the
// app badge right away, through the same `UnreadBadgeSetting` the refresh uses.
@MainActor
struct UnreadBadgeSettingTests {
  private func library(unread: Int, showUnreadBadge: Bool = true) throws -> ModelContainer {
    let container = try makeContainer(showUnreadBadge: showUnreadBadge)
    let context = container.mainContext
    let feed = try #require(try context.fetch(FetchDescriptor<Feed>()).first)
    for index in 0..<unread {
      context.insert(Item(id: "item-\(index)", title: "Item \(index)", feed: feed))
    }
    try context.save()
    return container
  }

  @Test func turningTheBadgeOffSavesTheSettingAndClearsTheBadgeAtOnce() async throws {
    let container = try library(unread: 2)
    let badge = RecordingBadge()
    let refresher = UnreadBadgeRefresher(context: container.mainContext, badge: badge)
    try await refresher.setShowUnreadBadge(false)
    #expect(await badge.updates == [.off])
    let fresh = ModelContext(container)
    #expect(try SyncStoreSchema.existingSettings(in: fresh)?.showUnreadBadge == false)
  }

  @Test func turningTheBadgeOnShowsTheUnreadCountAtOnce() async throws {
    let container = try library(unread: 3, showUnreadBadge: false)
    let badge = RecordingBadge()
    let refresher = UnreadBadgeRefresher(context: container.mainContext, badge: badge)
    try await refresher.setShowUnreadBadge(true)
    #expect(await badge.updates == [.count(3)])
    #expect(try SyncStoreSchema.existingSettings(in: ModelContext(container))?.showUnreadBadge == true)
  }

  @Test func aLibraryChangeRecountsUnderTheCurrentSetting() async throws {
    let container = try library(unread: 2)
    let badge = RecordingBadge()
    let refresher = UnreadBadgeRefresher(context: container.mainContext, badge: badge)
    let state = ItemState(itemID: "item-0")
    state.markRead(true, at: .now)
    container.mainContext.insert(state)
    try container.mainContext.save()
    await refresher.libraryDidChange()
    try await refresher.setShowUnreadBadge(false)
    await refresher.libraryDidChange()
    #expect(await badge.updates == [.count(1), .off, .off])
  }

  @Test func withNoSettingsRowTheDefaultIsOn() async throws {
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let badge = RecordingBadge()
    await UnreadBadgeRefresher(context: container.mainContext, badge: badge).libraryDidChange()
    #expect(await badge.updates == [.count(0)])
    #expect(try SyncStoreSchema.existingSettings(in: container.mainContext) == nil)
  }
}
