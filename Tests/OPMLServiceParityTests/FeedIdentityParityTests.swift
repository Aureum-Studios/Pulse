import FeedFetching
import Foundation
import Testing
@testable import OPMLService
@testable import StarterCatalog

/// Executable drift guard for the duplicated feed-identity rules: OPMLService (`FeedURLIdentity`)
/// and StarterCatalog (`StarterFeedIdentity`) each keep their own copy to stay Foundation-only, so every URL in this corpus must normalize
/// identically through FeedFetching's `FeedURLNormalizer`. If this fails, update one side to match
/// the other (or extract a shared identity module).
///
/// Builds only where FeedFetching builds (Apple platforms; FeedFetching needs CryptoKit).
struct FeedIdentityParityTests {
  static let corpus: [String] = [
    "https://example.com",
    "https://example.com/",
    "https://Example.COM:443/feeds/news/#section",
    "HTTP://EXAMPLE.com:80/Feed/",
    "http://example.com:8080/feed",
    "https://example.com:8443/x/",
    "https://example.com/feed?format=rss",
    "https://example.com/feed/?format=rss#frag",
    "https://example.com/?q=a&b=c",
    "https://example.com/a//",
    "https://example.com///",
    "https://example.com/path/With/Case.XML",
    "https://example.com/my%20feed.xml",
    "https://example.com/caf%C3%A9/rss",
    "https://user:pass@example.com/private/feed",
    "https://sub.domain.example.co.uk/rss.xml",
    "http://127.0.0.1:3000/feed",
    "https://[::1]:8443/feed/",
    "https://example.com/feed.json",
    "https://example.com/index.php?option=com_content&format=feed&type=rss",
    "https://example.com#only-fragment",
    "https://xn--caf-dma.example/rss",
  ]

  @Test(arguments: corpus)
  func opmlIdentityMatchesFeedFetchingNormalizer(_ raw: String) throws {
    let url = try #require(URL(string: raw))
    #expect(FeedURLIdentity.normalize(url) == FeedURLNormalizer.normalize(url))
  }

  @Test(arguments: corpus)
  func starterCatalogIdentityMatchesFeedFetchingNormalizer(_ raw: String) throws {
    let url = try #require(URL(string: raw))
    #expect(StarterFeedIdentity.normalize(url) == FeedURLNormalizer.normalize(url))
    #expect(StarterFeed(feedURL: url, title: "t").id == FeedURLNormalizer.normalize(url))
  }
}
