import FeedFetching
import Foundation
import SyncStore
import Testing
@testable import SyncStoreFeedFetching

/// AUR-70: the one FeedFetching → SyncStore mapping, used by refresh and by subscribe.
struct FeedFetchingMappingTests {
  @Test(arguments: [(FeedFormat.rss, StoredFeedFormat.rss), (.atom, .atom), (.json, .json)])
  func formatMapsCaseForCase(_ format: FeedFormat, _ stored: StoredFeedFormat) {
    #expect(StoredFeedFormat(format) == stored)
  }

  @Test func subscribedFeedCarriesIdentityAndMetadata() {
    let feed = NormalizedFeed(
      id: "https://example.com/feed", format: .atom, title: "Example",
      siteURL: URL(string: "https://example.com/"), iconURL: URL(string: "https://example.com/i.png"), items: [])
    #expect(
      SubscribedFeed(feed)
        == SubscribedFeed(
          normalizedURL: "https://example.com/feed", title: "Example", siteURL: "https://example.com/",
          iconURL: "https://example.com/i.png", format: .atom))
  }
}
