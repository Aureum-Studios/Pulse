import Foundation
import PulseDeepLink
import Testing

/// AUR-56: the widget → app deep link. Built by the widget, parsed by the app; both sides use this
/// one type, so the format can't drift.
struct ArticleDeepLinkTests {
  @Test(arguments: [
    "plain", "item 2/é?&=#", "https://example.com/a?b=c&d=e#f", "%41%2F", "  spaced  ", "a+b",
  ])
  func roundTripsAnyItemID(itemID: String) throws {
    let link = ArticleDeepLink(itemID: itemID, feedID: "https://feed.example/rss?x=1&y=2")
    let parsed = try #require(ArticleDeepLink(url: link.url))
    #expect(parsed == link)
  }

  @Test func roundTripsWithoutAFeed() throws {
    let link = ArticleDeepLink(itemID: "abc")
    #expect(ArticleDeepLink(url: link.url) == link)
  }

  @Test func usesThePulseSchemeAndArticleHost() {
    let url = ArticleDeepLink(itemID: "abc", feedID: "f").url
    #expect(url.scheme == ArticleDeepLink.scheme)
    #expect(ArticleDeepLink.scheme == "studios.aureum.pulse")
    #expect(url.host == "article")
    #expect(url.absoluteString == "studios.aureum.pulse://article?item=abc&feed=f")
  }

  @Test(arguments: [
    "https://article?item=abc",  // another scheme
    "studios.aureum.pulse://feed?item=abc",  // another host
    "studios.aureum.pulse://article",  // no item
    "studios.aureum.pulse://article?item=",  // empty item
    "studios.aureum.pulse://article?feed=f",  // feed only
    "studios.aureum.pulse://article/extra?item=abc",  // unexpected path
    "studios.aureum.pulse://user@article?item=abc",  // credentials
    "studios.aureum.pulse://article:80?item=abc",  // port
    "studios.aureum.pulse://article?item=a&item=b",  // ambiguous
  ])
  func rejectsAnythingElse(_ string: String) throws {
    let url = try #require(URL(string: string))
    #expect(ArticleDeepLink(url: url) == nil)
  }

  @Test func schemeAndHostAreCaseInsensitive() throws {
    let url = try #require(URL(string: "Studios.Aureum.Pulse://ARTICLE?item=abc"))
    #expect(ArticleDeepLink(url: url) == ArticleDeepLink(itemID: "abc"))
  }

  @Test func anEmptyFeedIsNoFeed() throws {
    let url = try #require(URL(string: "studios.aureum.pulse://article?item=abc&feed="))
    #expect(ArticleDeepLink(url: url) == ArticleDeepLink(itemID: "abc"))
  }

  @Test func unknownQueryItemsAreIgnoredForForwardCompatibility() throws {
    let url = try #require(URL(string: "studios.aureum.pulse://article?item=abc&source=widget"))
    #expect(ArticleDeepLink(url: url) == ArticleDeepLink(itemID: "abc"))
  }

  @Test func aPasswordIsRejected() throws {
    let url = try #require(URL(string: "studios.aureum.pulse://:pass@article?item=abc"))
    #expect(ArticleDeepLink(url: url) == nil)
  }

  @Test func duplicateFeedParametersAreRejected() throws {
    let url = try #require(URL(string: "studios.aureum.pulse://article?item=abc&feed=a&feed=b"))
    #expect(ArticleDeepLink(url: url) == nil)
  }

  @Test func aFragmentIsRejected() throws {
    let url = try #require(URL(string: "studios.aureum.pulse://article?item=abc#frag"))
    #expect(ArticleDeepLink(url: url) == nil)
  }

  @Test func reservedCharactersArePercentEncodedInTheQuery() {
    let url = ArticleDeepLink(itemID: "a+b&c=d/e?f#g", feedID: "x+y").url
    #expect(url.absoluteString == "studios.aureum.pulse://article?item=a%2Bb%26c%3Dd%2Fe%3Ff%23g&feed=x%2By")
    #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
      == "item=a%2Bb%26c%3Dd%2Fe%3Ff%23g&feed=x%2By")
  }

  @Test func anEmptyFeedIDIsOmittedFromTheURL() {
    let url = ArticleDeepLink(itemID: "abc", feedID: "").url
    #expect(url.absoluteString == "studios.aureum.pulse://article?item=abc")
    #expect(!url.absoluteString.contains("feed="))
  }
}
