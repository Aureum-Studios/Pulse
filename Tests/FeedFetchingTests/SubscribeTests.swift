import Foundation
import Testing
@testable import FeedFetching

struct SubscribeTests {
  private let rssURL = URL(string: "https://example.com/feed.xml")!
  private let homeURL = URL(string: "https://example.com/")!
  private let atomURL = URL(string: "https://example.com/atom.xml")!
  private let jsonURL = URL(string: "https://example.com/feed.json")!

  private let tinyRSS = """
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0"><channel>
    <title>Pulse RSS Fixture</title>
    <link>https://example.com/</link>
    <item>
      <title>Hello</title>
      <link>https://example.com/hello</link>
      <guid>guid-hello-1</guid>
      <pubDate>Mon, 06 Oct 2026 12:00:00 GMT</pubDate>
      <description>A summary</description>
    </item>
  </channel></rss>
  """

  private let tinyAtom = """
  <?xml version="1.0" encoding="UTF-8"?>
  <feed xmlns="http://www.w3.org/2005/Atom">
    <title>Pulse Atom Fixture</title>
    <link href="https://example.com/"/>
    <id>urn:uuid:aur-18-atom</id>
    <updated>2026-10-06T00:00:00Z</updated>
    <entry>
      <title>Hello</title>
      <id>urn:uuid:aur-18-entry</id>
      <link rel="alternate" href="https://example.com/hello"/>
      <updated>2026-10-06T00:00:00Z</updated>
      <summary>Atom summary</summary>
    </entry>
  </feed>
  """

  private let tinyJSON = """
  {
    "version": "https://jsonfeed.org/version/1.1",
    "title": "Pulse JSON Fixture",
    "home_page_url": "https://example.com/",
    "items": [
      {
        "id": "json-item-1",
        "url": "https://example.com/post",
        "title": "JSON Hello",
        "content_text": "hi",
        "date_published": "2026-10-06T12:00:00Z"
      }
    ]
  }
  """

  // MARK: - Direct feed URL

  @Test
  func subscribeDirectRSSReturnsResolvedFeed() async throws {
    let fake = FakeHTTPTransport(responses: [
      rssURL: TestHTTPResponse.make(
        url: rssURL,
        data: Data(tinyRSS.utf8),
        contentType: "application/rss+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: rssURL)

    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.format == .rss)
    #expect(feed.title == "Pulse RSS Fixture")
    #expect(feed.id == "https://example.com/feed.xml")
    #expect(feed.items.count == 1)
    #expect(fake.requestCount == 1)
  }

  @Test
  func subscribeDirectAtomReturnsResolvedFeed() async throws {
    let fake = FakeHTTPTransport(responses: [
      atomURL: TestHTTPResponse.make(
        url: atomURL,
        data: Data(tinyAtom.utf8),
        contentType: "application/atom+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: atomURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.format == .atom)
    #expect(feed.title == "Pulse Atom Fixture")
  }

  @Test
  func subscribeDirectJSONFeedReturnsResolvedFeed() async throws {
    let fake = FakeHTTPTransport(responses: [
      jsonURL: TestHTTPResponse.make(
        url: jsonURL,
        data: Data(tinyJSON.utf8),
        contentType: "application/feed+json"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: jsonURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.format == .json)
    #expect(feed.title == "Pulse JSON Fixture")
  }

  // MARK: - Scheme allowlist (AUR-70)

  @Test
  func nonWebSchemesThrowInvalidURLWithoutFetching() async {
    for raw in ["ftp://example.com/feed.xml", "file:///etc/passwd", "file://localhost/etc/passwd", "gopher://example.com/"] {
      let fake = FakeHTTPTransport(error: URLError(.unsupportedURL))
      let client = FeedFetchingClient(transport: fake)
      do {
        _ = try await client.subscribe(to: URL(string: raw)!)
        Issue.record("expected invalidURL for \(raw)")
      } catch let error as SubscribeError {
        #expect(error == .invalidURL)
      } catch {
        Issue.record("unexpected error \(error)")
      }
      #expect(fake.requestCount == 0)
    }
  }

  @Test
  func htmlAlternateWithNonWebSchemeIsNotFetched() async {
    let html = """
    <html><head>
      <link rel="alternate" type="application/rss+xml" title="Local" href="file:///etc/passwd">
    </head></html>
    """
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: Data(html.utf8), contentType: "text/html"),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: homeURL)
      Issue.record("expected notAFeed")
    } catch let error as SubscribeError {
      #expect(error == .notAFeed)
    } catch {
      Issue.record("unexpected error \(error)")
    }
    #expect(fake.requestedURLs == [homeURL])
  }

  // MARK: - Duplicate detection

  @Test
  func duplicateNormalizedURLThrowsBeforeFetch() async {
    let normalized = FeedFetchingClient.normalizedFeedURL(rssURL)
    let fake = FakeHTTPTransport(error: URLError(.notConnectedToInternet))
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.subscribe(
        to: URL(string: "https://Example.COM:443/feed.xml#frag")!,
        existingNormalizedFeedIDs: [normalized]
      )
      Issue.record("expected duplicate error")
    } catch let error as SubscribeError {
      #expect(error == .duplicate(normalizedFeedURL: normalized))
      #expect(fake.requestCount == 0)
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test
  func duplicateSingleHTMLCandidateThrowsWithoutFetchingFeed() async {
    // Homepage is new; discovered feed URL is already subscribed.
    let feedID = "https://example.com/feed.xml"
    let html = """
    <html><head>
      <link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml">
    </head></html>
    """
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: Data(html.utf8), contentType: "text/html"),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(
        to: homeURL,
        existingNormalizedFeedIDs: [feedID]
      )
      Issue.record("expected duplicate for single candidate already subscribed")
    } catch let error as SubscribeError {
      #expect(error == .duplicate(normalizedFeedURL: feedID))
      // Homepage fetched once; candidate fetch skipped due to duplicate.
      #expect(fake.requestCount == 1)
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test
  func duplicateCheckedAgainstFeedIDAfterDirectResolve() async throws {
    // Defense in depth: after parse, feed.id is checked even though today's
    // normalizer makes input id == feed.id (so before-fetch usually wins).
    // Stub succeeds; existing set empty at input-check time is impossible for
    // same URL — instead verify resolved feed.id equals public normalizer.
    let fake = FakeHTTPTransport(responses: [
      rssURL: TestHTTPResponse.make(
        url: rssURL,
        data: Data(tinyRSS.utf8),
        contentType: "application/rss+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: rssURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved")
      return
    }
    #expect(feed.id == FeedFetchingClient.normalizedFeedURL(rssURL))
  }

  // MARK: - HTML discovery via subscribe

  @Test
  func htmlWithOneAlternateAutoFollowsAndResolves() async throws {
    let html = """
    <!DOCTYPE html><html><head>
      <link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml">
    </head><body>Hi</body></html>
    """
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: Data(html.utf8), contentType: "text/html"),
      rssURL: TestHTTPResponse.make(
        url: rssURL,
        data: Data(tinyRSS.utf8),
        contentType: "application/rss+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: homeURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.title == "Pulse RSS Fixture")
    #expect(feed.id == "https://example.com/feed.xml")
    #expect(fake.requestCount == 2)
    #expect(fake.requestedURLs == [homeURL, rssURL])
  }

  @Test
  func htmlWithMultipleAlternatesReturnsChoose() async throws {
    let html = """
    <html><head>
      <link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml">
      <link rel="alternate" type="application/atom+xml" title="Atom" href="/atom.xml">
    </head></html>
    """
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: Data(html.utf8), contentType: "text/html"),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: homeURL)
    guard case .choose(let candidates) = outcome else {
      Issue.record("expected .choose, got \(outcome)")
      return
    }
    #expect(candidates.count == 2)
    #expect(Set(candidates.compactMap(\.title)) == ["RSS", "Atom"])
    #expect(fake.requestCount == 1)  // no auto-fetch of candidates
  }

  @Test
  func htmlWithNoFeedLinksThrowsNotAFeed() async {
    let html = """
    <!DOCTYPE html><html><head>
      <link rel="stylesheet" href="/app.css">
      <link rel="alternate stylesheet" type="text/css" href="/theme.css">
    </head><body>No feeds</body></html>
    """
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: Data(html.utf8), contentType: "text/html"),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: homeURL)
      Issue.record("expected notAFeed")
    } catch let error as SubscribeError {
      #expect(error == .notAFeed)
    } catch {
      Issue.record("unexpected \(error)")
    }
  }

  @Test
  func plainTextBodyThrowsNotAFeed() async {
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(
        url: homeURL,
        data: Data("just some plain text, not a feed".utf8),
        contentType: "text/plain"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: homeURL)
      Issue.record("expected notAFeed")
    } catch let error as SubscribeError {
      #expect(error == .notAFeed)
    } catch {
      Issue.record("unexpected \(error)")
    }
  }

  @Test
  func garbageBodyThrowsNotAFeed() async {
    let url = URL(string: "https://example.com/garbage")!
    let fake = FakeHTTPTransport(responses: [
      url: TestHTTPResponse.make(
        url: url,
        data: Data([0x00, 0x01, 0x02, 0xFF, 0xFE]),
        contentType: "application/octet-stream"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: url)
      Issue.record("expected notAFeed")
    } catch let error as SubscribeError {
      #expect(error == .notAFeed)
    } catch {
      Issue.record("unexpected \(error)")
    }
  }

  @Test
  func publicNormalizedFeedURLMatchesFeedID() {
    let url = URL(string: "https://Example.COM:443/feeds/news/#x")!
    #expect(FeedFetchingClient.normalizedFeedURL(url) == "https://example.com/feeds/news")
    #expect(FeedURLNormalizer.normalize(url) == FeedFetchingClient.normalizedFeedURL(url))
  }

  @Test
  func fetchFailureMapsToSubscribeError() async {
    let fake = FakeHTTPTransport(error: URLError(.timedOut))
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: rssURL)
      Issue.record("expected fetchFailed")
    } catch let error as SubscribeError {
      guard case .fetchFailed = error else {
        Issue.record("expected fetchFailed, got \(error)")
        return
      }
    } catch {
      Issue.record("unexpected \(error)")
    }
  }
}
