import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-70: SyncStore owns "add a subscribed feed to the library" (identity check by predicate,
/// insert, save, rollback), shared by pasted/starter subscribe and OPML import.
@MainActor
struct FeedSubscriptionsTests {
  private let container: ModelContainer
  private let context: ModelContext

  init() throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
  }

  private func feeds() throws -> [Feed] {
    try context.fetch(FetchDescriptor<Feed>()).sorted { $0.normalizedURL < $1.normalizedURL }
  }

  @Test func insertsANewFeedWithItsMetadata() throws {
    let inserted = try FeedSubscriptions.insertFeedIfAbsent(
      SubscribedFeed(
        normalizedURL: "https://example.com/feed", title: "Example", customTitle: "Mine",
        siteURL: "https://example.com", iconURL: "https://example.com/icon.png", format: .atom),
      in: context)
    #expect(inserted)
    let feed = try #require(try feeds().first)
    #expect(feed.normalizedURL == "https://example.com/feed")
    #expect(feed.title == "Example")
    #expect(feed.customTitle == "Mine")
    #expect(feed.siteURL == "https://example.com")
    #expect(feed.iconURL == "https://example.com/icon.png")
    #expect(feed.format == .atom)
    #expect(!context.hasChanges, "saved")
  }

  @Test func missingFormatKeepsTheFeedDefault() throws {
    try FeedSubscriptions.insertFeedIfAbsent(SubscribedFeed(normalizedURL: "https://example.com/feed"), in: context)
    #expect(try feeds().first?.format == .rss)
  }

  @Test func existingFeedIsLeftAloneAndNothingIsWritten() throws {
    context.insert(Feed(normalizedURL: "https://example.com/feed", title: "Original"))
    try context.save()
    let inserted = try FeedSubscriptions.insertFeedIfAbsent(
      SubscribedFeed(normalizedURL: "https://example.com/feed", title: "Other"), in: context)
    #expect(!inserted)
    #expect(try feeds().map(\.title) == ["Original"])
    #expect(!context.hasChanges)
  }

  @Test func isSubscribedLooksUpOneIdentity() throws {
    context.insert(Feed(normalizedURL: "https://a.example/feed"))
    try context.save()
    #expect(try FeedSubscriptions.isSubscribed("https://a.example/feed", in: context))
    #expect(try !FeedSubscriptions.isSubscribed("https://b.example/feed", in: context))
  }

  @Test func subscribedFeedIDsListsEveryIdentity() throws {
    context.insert(Feed(normalizedURL: "https://a.example/feed"))
    context.insert(Feed(normalizedURL: "https://b.example/feed"))
    try context.save()
    #expect(try FeedSubscriptions.subscribedFeedIDs(in: context) == ["https://a.example/feed", "https://b.example/feed"])
  }
}
