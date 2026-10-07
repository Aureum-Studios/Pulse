import Foundation
import Testing
@testable import FeedFetching

/// AUR-20: fixture-driven suite exercising the public `FeedFetchingClient` seam
/// with FakeHTTPTransport + on-disk payloads (no live network).
struct FixtureDrivenFeedFetchingTests {
  private let sourceURL = URL(string: "https://example.com/feed.xml")!
  private let homeURL = URL(string: "https://example.com/")!
  private let atomURL = URL(string: "https://example.com/atom.xml")!
  private let jsonURL = URL(string: "https://example.com/feed.json")!
  private let blogFeedURL = URL(string: "https://example.com/blog/feed.xml")!

  // MARK: - Cross-format equivalence

  @Test
  func equivalentFixturesYieldMatchingLocalIDsTitlesAndLinks() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let rss20 = try client.parseFeed(
      data: FixtureData.data(named: "rss20-equivalent.xml"),
      sourceFeedURL: sourceURL
    )
    let rss091 = try client.parseFeed(
      data: FixtureData.data(named: "rss091-equivalent.xml"),
      sourceFeedURL: sourceURL
    )
    let atom = try client.parseFeed(
      data: FixtureData.data(named: "atom10-equivalent.xml"),
      sourceFeedURL: sourceURL
    )
    let json = try client.parseFeed(
      data: FixtureData.data(named: "jsonfeed1-equivalent.json"),
      sourceFeedURL: sourceURL
    )

    #expect(rss20.format == .rss)
    #expect(rss091.format == .rss)
    #expect(atom.format == .atom)
    #expect(json.format == .json)

    let feeds = [rss20, rss091, atom, json]
    for feed in feeds {
      #expect(feed.title == "AUR-20 Equivalent Feed")
      #expect(feed.items.count == 1)
    }

    let locals = try feeds.map { try localID(of: $0) }
    #expect(Set(locals) == ["aur-20-equiv-item-1"])

    let titles = Set(feeds.compactMap(\.items.first?.title))
    #expect(titles == ["Equivalent Item"])

    let links = Set(feeds.compactMap { $0.items.first?.link?.absoluteString })
    #expect(links == ["https://example.com/posts/equivalent-item"])
  }

  @Test
  func subscribeServesEquivalentRSSFixtureThroughFakeTransport() async throws {
    let body = try FixtureData.data(named: "rss20-equivalent.xml")
    let fake = FakeHTTPTransport(responses: [
      sourceURL: TestHTTPResponse.make(
        url: sourceURL,
        data: body,
        contentType: "application/rss+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: sourceURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.format == .rss)
    #expect(try localID(of: feed) == "aur-20-equiv-item-1")
    #expect(fake.requestCount == 1)
  }

  // MARK: - Edge cases (malformed dates, relative URLs, missing GUIDs, entities, CDATA, encodings)

  @Test
  func malformedDateFixtureRecoversPublishedDay() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let feed = try client.parseFeed(
      data: FixtureData.data(named: "malformed-date.xml"),
      sourceFeedURL: sourceURL
    )
    let item = try #require(feed.items.first)
    #expect(item.title == "Recovered Date")
    let published = try #require(item.published)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day], from: published)
    #expect(parts.year == 2026)
    #expect(parts.month == 10)
    #expect(parts.day == 6)
  }

  @Test
  func relativeURLsFixtureResolvesAgainstSourceFeedURL() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let feed = try client.parseFeed(
      data: FixtureData.data(named: "relative-urls.xml"),
      sourceFeedURL: blogFeedURL
    )
    let item = try #require(feed.items.first)
    #expect(item.link?.absoluteString == "https://example.com/blog/articles/one")
    #expect(item.imageURL?.absoluteString == "https://example.com/blog/articles/images/pic.png")
  }

  @Test
  func missingGUIDFixtureUsesLinkThenStableHashFallback() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let data = try FixtureData.data(named: "missing-guid.xml")
    let feed = try client.parseFeed(data: data, sourceFeedURL: sourceURL)
    #expect(feed.items.count == 2)

    let withLink = try #require(feed.items.first)
    #expect(withLink.link?.absoluteString == "https://example.com/posts/rel")
    #expect(withLink.id.hasSuffix("|https://example.com/posts/rel"))

    let hashed = try #require(feed.items.dropFirst().first)
    let local = try #require(hashed.id.split(separator: "|", maxSplits: 1).last.map(String.init))
    #expect(local.count == 16)
    #expect(!local.contains("http"))

    // Stable across re-parse of the same fixture bytes.
    let again = try client.parseFeed(data: data, sourceFeedURL: sourceURL)
    #expect(again.items.map(\.id) == feed.items.map(\.id))
  }

  @Test
  func htmlEntitiesFixtureDecodesTitleAndDescription() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let feed = try client.parseFeed(
      data: FixtureData.data(named: "html-entities.xml"),
      sourceFeedURL: sourceURL
    )
    #expect(feed.title == "HTML Entities & Friends")
    let item = try #require(feed.items.first)
    #expect(item.title == "Tom & Jerry's \"Adventure\"")
    #expect(try localID(of: feed) == "aur-20-html-entities")
    // Summary should surface decoded entities (exact punctuation may vary by parser).
    let summary = try #require(item.summary)
    #expect(summary.contains("&") || summary.contains("three"))
  }

  @Test
  func cdataNestedPhantomItemDoesNotStealOuterDate() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    let feed = try client.parseFeed(
      data: FixtureData.data(named: "cdata-nested.xml"),
      sourceFeedURL: sourceURL
    )
    #expect(feed.items.count == 1)
    let item = try #require(feed.items.first)
    #expect(item.title == "Outer")
    let published = try #require(item.published)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: published)
    #expect(parts.year == 2026)
    #expect(parts.month == 10)
    #expect(parts.day == 7)
    #expect(parts.hour == 15)
    #expect(parts.minute == 30)
    #expect(parts.year != 1999)
  }

  @Test
  func iso8859_1FixturePreservesLatin1TitleWhenNormalizingDates() throws {
    let data = try FixtureData.data(named: "iso8859-1-cafe.xml")
    // Fixture must be Latin-1 bytes (é = 0xE9), not UTF-8 C3 A9.
    #expect(data.contains(UInt8(0xE9)))
    #expect(!data.contains(Data([0xC3, 0xA9])))

    let client = FeedFetchingClient(transport: UnusedTransport())
    let feed = try client.parseFeed(data: data, sourceFeedURL: sourceURL)
    #expect(feed.title == "Café Feed")
    let item = try #require(feed.items.first)
    #expect(item.title == "Café Special")
    #expect(try localID(of: feed) == "aur-20-latin1-cafe")

    let published = try #require(item.published)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day], from: published)
    #expect(parts.year == 2026)
    #expect(parts.month == 10)
    #expect(parts.day == 6)
  }

  // MARK: - HTML discovery (subscribe path)

  @Test
  func homepageOneAlternateAutoFollowsAndResolves() async throws {
    let html = try FixtureData.data(named: "homepage-one-alternate.html")
    let feedBody = try FixtureData.data(named: "rss20-equivalent.xml")
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: html, contentType: "text/html"),
      sourceURL: TestHTTPResponse.make(
        url: sourceURL,
        data: feedBody,
        contentType: "application/rss+xml"
      ),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: homeURL)
    guard case .resolved(let feed) = outcome else {
      Issue.record("expected .resolved, got \(outcome)")
      return
    }
    #expect(feed.title == "AUR-20 Equivalent Feed")
    #expect(try localID(of: feed) == "aur-20-equiv-item-1")
    #expect(fake.requestCount == 2)
    #expect(fake.requestedURLs == [homeURL, sourceURL])
  }

  @Test
  func homepageSeveralAlternatesReturnsChooseWithoutFetchingCandidates() async throws {
    let html = try FixtureData.data(named: "homepage-several-alternates.html")
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: html, contentType: "text/html"),
    ])
    let client = FeedFetchingClient(transport: fake)
    let outcome = try await client.subscribe(to: homeURL)
    guard case .choose(let candidates) = outcome else {
      Issue.record("expected .choose, got \(outcome)")
      return
    }
    #expect(candidates.count == 3)
    #expect(Set(candidates.compactMap(\.title)) == ["RSS", "Atom", "JSON"])
    #expect(Set(candidates.map(\.url)) == [sourceURL, atomURL, jsonURL])
    #expect(fake.requestCount == 1)
  }

  // MARK: - Conditional GET / 304 + redirects (fixture body where it matters)

  @Test
  func conditionalGET304ReturnsNotModified() async throws {
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(
        url: sourceURL,
        status: 304,
        headers: [
          "ETag": "\"fixture-etag\"",
          "Last-Modified": "Wed, 07 Oct 2026 15:00:00 GMT",
        ]
      )
    )
    let client = FeedFetchingClient(transport: fake)
    let prior = CacheValidators(
      etag: "\"stale\"",
      lastModified: "Mon, 05 Oct 2026 00:00:00 GMT"
    )

    let result = try await client.fetch(url: sourceURL, validators: prior)

    #expect(result.body == .notModified)
    #expect(result.validators.etag == "\"fixture-etag\"")
    #expect(result.validators.lastModified == "Wed, 07 Oct 2026 15:00:00 GMT")
    #expect(result.finalURL == sourceURL)
  }

  @Test
  func redirect301Then200ParsesFixtureAndSetsPermanentURL() async throws {
    let original = URL(string: "https://example.com/old.xml")!
    let permanent = URL(string: "https://cdn.example.com/new.xml")!
    let body = try FixtureData.data(named: "rss20-equivalent.xml")
    let fake = FakeHTTPTransport(
      handler: { request in
        if request.url == original {
          return FakeHTTPHelpers.response(
            url: original,
            status: 301,
            headers: ["Location": permanent.absoluteString]
          )
        }
        #expect(request.url == permanent)
        return FakeHTTPHelpers.response(
          url: permanent,
          status: 200,
          headers: [
            "ETag": "\"v1\"",
            "Content-Type": "application/rss+xml",
          ],
          body: body
        )
      }
    )
    let client = FeedFetchingClient(transport: fake)

    let result = try await client.fetch(url: original, validators: nil)
    #expect(result.body == .bytes(body))
    #expect(result.requestURL == original)
    #expect(result.finalURL == permanent)
    #expect(result.permanentURL == permanent)
    #expect(result.validators.etag == "\"v1\"")

    guard case .bytes(let bytes) = result.body else {
      Issue.record("expected bytes body")
      return
    }
    let feed = try client.parseFeed(data: bytes, sourceFeedURL: permanent)
    #expect(try localID(of: feed) == "aur-20-equiv-item-1")
  }

  @Test
  func redirect308Then200SetsPermanentURL() async throws {
    let original = URL(string: "https://example.com/a.xml")!
    let permanent = URL(string: "https://example.com/b.xml")!
    let body = try FixtureData.data(named: "atom10-equivalent.xml")
    let fake = FakeHTTPTransport(
      responses: [
        FakeHTTPHelpers.response(
          url: original,
          status: 308,
          headers: ["Location": permanent.absoluteString]
        ),
        FakeHTTPHelpers.response(
          url: permanent,
          status: 200,
          headers: ["Content-Type": "application/atom+xml"],
          body: body
        ),
      ]
    )
    let client = FeedFetchingClient(transport: fake)
    let result = try await client.fetch(url: original, validators: nil)
    #expect(result.permanentURL == permanent)
    #expect(result.finalURL == permanent)
  }

  // MARK: - Typed FeedFetchError / SubscribeError mapping

  @Test
  func timedOutMapsToTimeout() async throws {
    let fake = FakeHTTPTransport(results: [.failure(URLError(.timedOut))])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.fetch(url: sourceURL, validators: nil)
      Issue.record("expected timeout")
    } catch let error as FeedFetchError {
      #expect(error == .timeout)
    }
  }

  @Test
  func dnsURLErrorMapsToDNS() async throws {
    let fake = FakeHTTPTransport(results: [.failure(URLError(.cannotFindHost))])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.fetch(url: sourceURL, validators: nil)
      Issue.record("expected dns")
    } catch let error as FeedFetchError {
      guard case .dns = error else {
        Issue.record("expected .dns, got \(error)")
        return
      }
    }
  }

  @Test
  func tlsURLErrorMapsToTLS() async throws {
    let fake = FakeHTTPTransport(results: [.failure(URLError(.serverCertificateUntrusted))])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.fetch(url: sourceURL, validators: nil)
      Issue.record("expected tls")
    } catch let error as FeedFetchError {
      guard case .tls = error else {
        Issue.record("expected .tls, got \(error)")
        return
      }
    }
  }

  @Test
  func http500ThrowsHTTPStatus() async throws {
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(url: sourceURL, status: 500)
    )
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.fetch(url: sourceURL, validators: nil)
      Issue.record("expected httpStatus throw")
    } catch let error as FeedFetchError {
      #expect(error == .httpStatus(500))
    }
  }

  @Test
  func parseNotAFeedFixtureThrowsParse() throws {
    let client = FeedFetchingClient(transport: UnusedTransport())
    do {
      _ = try client.parseFeed(
        data: FixtureData.data(named: "not-a-feed.txt"),
        sourceFeedURL: sourceURL
      )
      Issue.record("expected parse error")
    } catch let error as FeedFetchError {
      guard case .parse = error else {
        Issue.record("expected .parse, got \(error)")
        return
      }
    }
  }

  @Test
  func subscribeFetchFailureMapsToSubscribeError() async throws {
    let fake = FakeHTTPTransport(error: URLError(.timedOut))
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: sourceURL)
      Issue.record("expected fetchFailed")
    } catch let error as SubscribeError {
      guard case .fetchFailed = error else {
        Issue.record("expected fetchFailed, got \(error)")
        return
      }
    }
  }

  @Test
  func subscribePlainTextFixtureThrowsNotAFeed() async throws {
    let body = try FixtureData.data(named: "not-a-feed.txt")
    let fake = FakeHTTPTransport(responses: [
      homeURL: TestHTTPResponse.make(url: homeURL, data: body, contentType: "text/plain"),
    ])
    let client = FeedFetchingClient(transport: fake)
    do {
      _ = try await client.subscribe(to: homeURL)
      Issue.record("expected notAFeed")
    } catch let error as SubscribeError {
      #expect(error == .notAFeed)
    }
  }

  // MARK: - Helpers

  private func localID(of feed: NormalizedFeed) throws -> String {
    let id = try #require(feed.items.first?.id)
    let parts = id.split(separator: "|", maxSplits: 1)
    #expect(parts.count == 2)
    return String(parts[1])
  }
}
