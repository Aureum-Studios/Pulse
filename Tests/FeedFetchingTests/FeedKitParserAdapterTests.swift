import Foundation
import Testing
@testable import FeedFetching

struct FeedKitParserAdapterTests {
  private let sourceURL = URL(string: "https://example.com/feed.xml")!

  @Test
  func parseFeedAcceptsTinyRSSFixture() throws {
    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Pulse RSS Fixture</title>
        <link>https://example.com/</link>
        <description>Tiny RSS for AUR-17</description>
        <item>
          <title>Hello</title>
          <link>https://example.com/hello</link>
          <guid>guid-hello-1</guid>
          <pubDate>Mon, 06 Oct 2026 12:00:00 GMT</pubDate>
          <description>A summary</description>
        </item>
      </channel>
    </rss>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(rss.utf8), sourceFeedURL: sourceURL)
    #expect(parsed.format == .rss)
    #expect(parsed.title == "Pulse RSS Fixture")
    #expect(parsed.id == "https://example.com/feed.xml")
    #expect(parsed.items.count == 1)
    let item = try #require(parsed.items.first)
    #expect(item.title == "Hello")
    #expect(item.link?.absoluteString == "https://example.com/hello")
    #expect(item.id == "https://example.com/feed.xml|guid-hello-1")
    #expect(item.summary == "A summary")
    #expect(item.published != nil)
  }

  @Test
  func parseFeedAcceptsTinyAtomFixture() throws {
    let atom = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Pulse Atom Fixture</title>
      <link href="https://example.com/"/>
      <id>urn:uuid:aur-17-atom</id>
      <updated>2026-10-06T00:00:00Z</updated>
      <entry>
        <title>Hello</title>
        <id>urn:uuid:aur-17-entry</id>
        <link rel="alternate" href="https://example.com/hello"/>
        <updated>2026-10-06T00:00:00Z</updated>
        <published>2026-10-06T00:00:00Z</published>
        <summary>Atom summary</summary>
        <author><name>Ada</name></author>
      </entry>
    </feed>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(atom.utf8), sourceFeedURL: sourceURL)
    #expect(parsed.format == .atom)
    #expect(parsed.title == "Pulse Atom Fixture")
    #expect(parsed.items.count == 1)
    let item = try #require(parsed.items.first)
    #expect(item.id == "https://example.com/feed.xml|urn:uuid:aur-17-entry")
    #expect(item.link?.absoluteString == "https://example.com/hello")
    #expect(item.author == "Ada")
    #expect(item.summary == "Atom summary")
  }

  @Test
  func parseJSONFeedUsesImageField() throws {
    let json = """
    {
      "version": "https://jsonfeed.org/version/1.1",
      "title": "Pulse JSON Fixture",
      "home_page_url": "https://example.com/",
      "items": [
        {
          "id": "json-item-1",
          "url": "https://example.com/post",
          "title": "JSON Hello",
          "content_html": "<p>Hi</p>",
          "image": "https://cdn.example.com/cover.jpg",
          "date_published": "2026-10-06T12:00:00Z"
        }
      ]
    }
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(json.utf8), sourceFeedURL: sourceURL)
    #expect(parsed.format == .json)
    #expect(parsed.title == "Pulse JSON Fixture")
    let item = try #require(parsed.items.first)
    #expect(item.id == "https://example.com/feed.xml|json-item-1")
    #expect(item.imageURL?.absoluteString == "https://cdn.example.com/cover.jpg")
  }

  @Test
  func parseFeedRecoversMalformedPubDateViaFeedDateParser() throws {
    // FeedKit's permissive RFC822/3339/ISO parsers leave this pubDate as nil
    // (space separator, no timezone). FeedDateParser recovers it via pre-normalize
    // so FeedKit sees a canonical RFC 822 string.
    let malformed = "2026-10-06 12:00:00"
    #expect(FeedDateParser.parse(malformed) != nil)

    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Tolerant Dates</title>
        <link>https://example.com/</link>
        <item>
          <title>Recovered</title>
          <link>https://example.com/recovered</link>
          <guid>guid-recovered-date</guid>
          <pubDate>\(malformed)</pubDate>
          <description>Date recovered by FeedDateParser</description>
        </item>
      </channel>
    </rss>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(rss.utf8), sourceFeedURL: sourceURL)
    let item = try #require(parsed.items.first)
    let published = try #require(item.published)

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day], from: published)
    #expect(parts.year == 2026)
    #expect(parts.month == 10)
    #expect(parts.day == 6)
  }

  /// Nested `<item>…<pubDate>1999-…</pubDate>…</item>` inside CDATA must never
  /// bind to the outer item. Pre-normalization rewrites only real date elements
  /// (CDATA masked), so the outer recoverable pubDate wins.
  @Test
  func parseFeedIgnoresNestedItemPubDateInsideCDATA() throws {
    let outerMalformed = "2026-10-07 15:30:00"
    #expect(FeedDateParser.parse(outerMalformed) != nil)

    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Nested Phantom Dates</title>
        <link>https://example.com/</link>
        <item>
          <title>Outer</title>
          <link>https://example.com/outer</link>
          <guid>guid-outer-nested-cdata</guid>
          <pubDate>\(outerMalformed)</pubDate>
          <description><![CDATA[
            Copied markup with a fake item:
            <item>
              <title>Phantom</title>
              <pubDate>1999-01-01 00:00:00</pubDate>
            </item>
          ]]></description>
        </item>
      </channel>
    </rss>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(rss.utf8), sourceFeedURL: sourceURL)
    #expect(parsed.items.count == 1)
    let item = try #require(parsed.items.first)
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
    // Explicitly not the phantom nested 1999-01-01 date.
    #expect(parts.year != 1999)
  }

  /// ISO-8859-1 feed bytes must not mojibake when a recoverable pubDate forces
  /// a rewrite: declaration is aligned to UTF-8 with the re-emitted body.
  @Test
  func parseFeedPreservesLatin1TitleWhenNormalizingDates() throws {
    let malformed = "2026-10-06 12:00:00"
    #expect(FeedDateParser.parse(malformed) != nil)

    // Source string uses Unicode; we encode as ISO-8859-1 so é is a single 0xE9
    // byte (not UTF-8 C3 A9). Declaration claims ISO-8859-1 to match.
    let xml = """
    <?xml version="1.0" encoding="ISO-8859-1"?>
    <rss version="2.0">
      <channel>
        <title>Café Feed</title>
        <link>https://example.com/</link>
        <item>
          <title>Café Special</title>
          <link>https://example.com/cafe</link>
          <guid>guid-latin1-cafe</guid>
          <pubDate>\(malformed)</pubDate>
          <description>latin1 title round-trip</description>
        </item>
      </channel>
    </rss>
    """
    let data = try #require(xml.data(using: .isoLatin1))
    // Sanity: latin1 bytes differ from UTF-8 for Café (é = 0xE9 vs C3 A9).
    #expect(data != Data(xml.utf8))

    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: data, sourceFeedURL: sourceURL)
    #expect(parsed.title == "Café Feed")
    let item = try #require(parsed.items.first)
    #expect(item.title == "Café Special")

    let published = try #require(item.published)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day], from: published)
    #expect(parts.year == 2026)
    #expect(parts.month == 10)
    #expect(parts.day == 6)
  }
}

/// Transport that must never be called by parse-only tests.
private struct UnusedTransport: HTTPTransport {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    Issue.record("parseFeed must not hit the network transport")
    throw URLError(.notConnectedToInternet)
  }
}
