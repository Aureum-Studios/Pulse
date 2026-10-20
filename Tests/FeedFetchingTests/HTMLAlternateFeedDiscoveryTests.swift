import Foundation
import Testing
@testable import FeedFetching

struct HTMLAlternateFeedDiscoveryTests {
  private let base = URL(string: "https://Example.COM/blog/")!

  @Test
  func discoversAlternateWithFeedMIMEAndTitle() {
    let html = """
    <html><head>
      <link rel="alternate" type="application/rss+xml" title="Blog RSS" href="/feed.xml">
    </head></html>
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].url.absoluteString == "https://Example.COM/feed.xml")
    #expect(candidates[0].title == "Blog RSS")
    #expect(candidates[0].mimeType == "application/rss+xml")
  }

  @Test
  func attributeOrderAndSelfClosingDoNotMatter() {
    let html = """
    <link href='/atom.xml' title='Atom' type="application/atom+xml" rel="alternate" />
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].url.absoluteString == "https://Example.COM/atom.xml")
    #expect(candidates[0].title == "Atom")
  }

  @Test
  func relAlternateWithExtraTokensIsAccepted() {
    let html = """
    <link rel="alternate something" type="application/rss+xml" href="/feed2.xml" title="Extra">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].title == "Extra")
  }

  @Test
  func alternateStylesheetIsNotAFeedCandidate() {
    let html = """
    <link rel="alternate stylesheet" type="text/css" href="/theme.css" title="Theme">
    <link rel="stylesheet" type="text/css" href="/main.css">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.isEmpty)
  }

  @Test
  func relativeHrefResolvesAgainstBaseURL() {
    let html = """
    <link rel="alternate" type="application/rss+xml" href="feeds/news.xml" title="News">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].url.absoluteString == "https://Example.COM/blog/feeds/news.xml")
  }

  @Test
  func deduplicatesByNormalizedURL() {
    let html = """
    <link rel="alternate" type="application/rss+xml" title="A" href="https://example.com/feed.xml#x">
    <link rel="alternate" type="application/rss+xml" title="B" href="https://Example.COM:443/feed.xml/">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].title == "A")
  }

  @Test
  func multipleDistinctAlternatesReturned() {
    let html = """
    <html><head>
      <link rel="alternate" type="application/rss+xml" title="RSS" href="/rss.xml">
      <link rel="alternate" type="application/atom+xml" title="Atom" href="/atom.xml">
      <link rel="alternate" type="application/feed+json" title="JSON" href="/feed.json">
    </head></html>
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 3)
    let titles = Set(candidates.compactMap(\.title))
    #expect(titles == ["RSS", "Atom", "JSON"])
  }

  @Test
  func missingTypeUsesFeedPathHeuristic() {
    let html = """
    <link rel="alternate" href="/feed.xml" title="No Type">
    <link rel="alternate" href="/about" title="Not Feed">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].title == "No Type")
  }

  @Test
  func applicationXmlAcceptedWhenHrefLooksLikeFeed() {
    let html = """
    <link rel="alternate" type="application/xml" href="/feed.xml" title="XML Feed">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.count == 1)
    #expect(candidates[0].url.absoluteString == "https://Example.COM/feed.xml")
    #expect(candidates[0].title == "XML Feed")
    #expect(candidates[0].mimeType == "application/xml")
  }

  @Test
  func textXmlRejectedWhenHrefDoesNotLookLikeFeed() {
    let html = """
    <link rel="alternate" type="text/xml" href="/about" title="Not Feed">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.isEmpty)
  }

  /// AUR-70: only http(s) alternates are candidates; a page can't point the client elsewhere.
  @Test
  func nonWebAlternatesAreIgnored() {
    let html = """
    <link rel="alternate" type="application/rss+xml" href="file:///etc/passwd">
    <link rel="alternate" type="application/rss+xml" href="javascript:alert(1)">
    <link rel="alternate" type="application/rss+xml" href="ftp://example.com/feed.xml">
    <link rel="alternate" type="application/rss+xml" href="/feed.xml">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.map(\.url.absoluteString) == ["https://Example.COM/feed.xml"])
  }

  /// AUR-70 r1 (O3): a page can't hand the client credentials to send.
  @Test
  func alternatesWithCredentialsAreIgnored() {
    let html = """
    <link rel="alternate" type="application/rss+xml" href="https://user:secret@evil.example/feed.xml">
    <link rel="alternate" type="application/rss+xml" href="https://user@evil.example/feed.xml">
    <link rel="alternate" type="application/rss+xml" href="/feed.xml">
    """
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: base)
    #expect(candidates.map(\.url.absoluteString) == ["https://Example.COM/feed.xml"])
  }
}
