import Foundation
import Testing
@testable import OPMLService

/// `FeedURLIdentity` is a copy of FeedFetching's `FeedURLNormalizer` (FeedFetching pulls in FeedKit
/// and doesn't build on Linux). These cases pin the expected rules here so this suite stays
/// FeedFetching-free and runs on Linux; the executable drift guard that compares the two
/// implementations over a shared corpus is `OPMLServiceParityTests` (macOS only).
struct OPMLFeedURLTests {
  @Test(arguments: [
    ("https://Example.COM:443/feeds/news/#section", "https://example.com/feeds/news"),
    ("https://Example.com/", "https://example.com"),
    ("HTTP://EXAMPLE.com:80/Feed/", "http://example.com/Feed"),
    ("https://example.com:8443/x", "https://example.com:8443/x"),
    ("https://example.com/feed?format=rss#x", "https://example.com/feed?format=rss"),
    ("https://example.com/a//", "https://example.com/a"),
  ])
  func identityMatchesFeedFetchingRules(raw: String, expected: String) throws {
    let url = try #require(URL(string: raw))
    #expect(FeedURLIdentity.normalize(url) == expected)
  }

  @Test(arguments: [
    ("feed://example.com/rss", "http://example.com/rss"),
    ("feed:https://example.com/rss", "https://example.com/rss"),
    ("feeds://example.com/rss", "https://example.com/rss"),
    ("//example.com/rss", "https://example.com/rss"),
    ("example.com/rss", "https://example.com/rss"),
    ("localhost:8080/feed", "https://localhost:8080/feed"),
    ("  \thttps://example.com/x\n ", "https://example.com/x"),
    ("https://example.com/a b", "https://example.com/a%20b"),
    ("https://example.com/?q=a&amp;b=c", "https://example.com?q=a&b=c"),
  ])
  func cleansUpRawValues(raw: String, expected: String) throws {
    let url = try OPMLFeedURL.resolve(raw, base: nil).get()
    #expect(FeedURLIdentity.normalize(url) == expected)
  }

  @Test(arguments: ["feed.xml", "/feed.xml", "../rss", "feeds/main"])
  func relativeWithoutBaseFails(raw: String) {
    #expect(throws: OPMLImportSummary.FailureReason.invalidURL) {
      try OPMLFeedURL.resolve(raw, base: nil).get()
    }
  }

  @Test
  func relativeResolvesAgainstBase() throws {
    let base = URL(string: "https://example.com/blog/index.html")!
    #expect(try OPMLFeedURL.resolve("feed.xml", base: base).get().absoluteString == "https://example.com/blog/feed.xml")
    #expect(try OPMLFeedURL.resolve("/rss", base: base).get().absoluteString == "https://example.com/rss")
  }

  @Test
  func htmlEntityTableCoversLatin1Range() {
    #expect(HTMLEntities.table["nbsp"] == 160)
    #expect(HTMLEntities.table["yuml"] == 255)
    #expect(HTMLEntities.table.count == 5 + 37 + 96)
    #expect(HTMLEntities.decode("&lt;b&gt; &#x41;&#66; &copy; &nope;") == "<b> AB © &nope;")
  }
}
