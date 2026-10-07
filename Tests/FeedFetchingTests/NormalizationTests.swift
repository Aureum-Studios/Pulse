import Foundation
import Testing
@testable import FeedFetching

struct NormalizationTests {
  private let sourceURL = URL(string: "https://example.com/feeds/news/")!
  private let client = FeedFetchingClient(transport: UnusedTransport())

  @Test
  func missingGUIDFallsBackToLinkThenHash() throws {
    let withLink = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <title>T</title><link>https://example.com/</link>
      <item>
        <title>No GUID</title>
        <link>/posts/rel</link>
        <pubDate>Mon, 06 Oct 2026 12:00:00 GMT</pubDate>
      </item>
    </channel></rss>
    """
    let feed = try client.parseFeed(data: Data(withLink.utf8), sourceFeedURL: sourceURL)
    let item = try #require(feed.items.first)
    #expect(item.link?.absoluteString == "https://example.com/posts/rel")
    #expect(item.id.hasSuffix("|https://example.com/posts/rel"))

    let noLink = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <title>T</title><link>https://example.com/</link>
      <item>
        <title>Hash Me</title>
        <pubDate>Mon, 06 Oct 2026 12:00:00 GMT</pubDate>
      </item>
    </channel></rss>
    """
    let a = try client.parseFeed(data: Data(noLink.utf8), sourceFeedURL: sourceURL)
    let b = try client.parseFeed(data: Data(noLink.utf8), sourceFeedURL: sourceURL)
    let localA = try #require(a.items.first?.id.split(separator: "|", maxSplits: 1).last.map(String.init))
    let localB = try #require(b.items.first?.id.split(separator: "|", maxSplits: 1).last.map(String.init))
    #expect(localA == localB)
    #expect(localA.count == 16)
    #expect(!localA.contains("http"))
  }

  @Test
  func relativeLinkAndImgResolveAgainstSourceFeedURL() throws {
    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"
         xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel>
        <title>Rel</title>
        <link>https://example.com/</link>
        <item>
          <title>Relative</title>
          <guid>rel-1</guid>
          <link>articles/one</link>
          <content:encoded><![CDATA[<p><img src="images/pic.png"></p>]]></content:encoded>
        </item>
      </channel>
    </rss>
    """
    let base = URL(string: "https://example.com/blog/feed.xml")!
    let feed = try client.parseFeed(data: Data(rss.utf8), sourceFeedURL: base)
    let item = try #require(feed.items.first)
    #expect(item.link?.absoluteString == "https://example.com/blog/articles/one")
    #expect(item.imageURL?.absoluteString == "https://example.com/blog/articles/images/pic.png")
  }

  @Test
  func imageEnclosureWinsAndAudioIsIgnored() throws {
    let imageEnc = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <title>T</title><link>https://example.com/</link>
      <item>
        <title>Img</title>
        <guid>img-1</guid>
        <link>https://example.com/a</link>
        <enclosure url="https://cdn.example.com/photo.jpg" type="image/jpeg" length="100"/>
        <description><![CDATA[<img src="https://cdn.example.com/other.png">]]></description>
      </item>
    </channel></rss>
    """
    let imgFeed = try client.parseFeed(
      data: Data(imageEnc.utf8),
      sourceFeedURL: URL(string: "https://example.com/feed.xml")!
    )
    #expect(imgFeed.items.first?.imageURL?.absoluteString == "https://cdn.example.com/photo.jpg")

    let audioEnc = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <title>T</title><link>https://example.com/</link>
      <item>
        <title>Pod</title>
        <guid>pod-1</guid>
        <link>https://example.com/a</link>
        <enclosure url="https://cdn.example.com/ep.mp3" type="audio/mpeg" length="999"/>
        <description><![CDATA[<img src="https://cdn.example.com/cover.png">]]></description>
      </item>
    </channel></rss>
    """
    let audioFeed = try client.parseFeed(
      data: Data(audioEnc.utf8),
      sourceFeedURL: URL(string: "https://example.com/feed.xml")!
    )
    #expect(audioFeed.items.first?.imageURL?.absoluteString == "https://cdn.example.com/cover.png")
    #expect(audioFeed.items.first?.imageURL?.absoluteString != "https://cdn.example.com/ep.mp3")
  }

  @Test
  func mediaThumbnailUsedWhenNoImageEnclosure() throws {
    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
      <channel>
        <title>T</title><link>https://example.com/</link>
        <item>
          <title>Media</title>
          <guid>media-1</guid>
          <link>https://example.com/a</link>
          <enclosure url="https://cdn.example.com/ep.mp3" type="audio/mpeg" length="1"/>
          <media:thumbnail url="https://cdn.example.com/thumb.jpg"/>
        </item>
      </channel>
    </rss>
    """
    let feed = try client.parseFeed(
      data: Data(rss.utf8),
      sourceFeedURL: URL(string: "https://example.com/feed.xml")!
    )
    #expect(feed.items.first?.imageURL?.absoluteString == "https://cdn.example.com/thumb.jpg")
  }

  @Test
  func feedDateParserToleratesMalformedStrings() {
    #expect(FeedDateParser.parse("  2026-10-06T12:00:00Z  ") != nil)
    #expect(FeedDateParser.parse("2026-10-06T12:00:00+0500") != nil)
    #expect(FeedDateParser.parse("Mon, 06 Oct 2026 12:00:00 GMT") != nil)
    #expect(FeedDateParser.parse("2026-10-06 12:00:00") != nil)
    #expect(FeedDateParser.parse("not a date") == nil)
    #expect(FeedDateParser.parse(nil) == nil)
  }

  @Test
  func feedURLNormalizerLowercasesHostStripsFragmentPortAndSlash() {
    let url = URL(string: "https://Example.COM:443/feeds/news/#section")!
    #expect(FeedURLNormalizer.normalize(url) == "https://example.com/feeds/news")

    let root = URL(string: "https://Example.com/")!
    #expect(FeedURLNormalizer.normalize(root) == "https://example.com")
  }

  @Test
  func identityLadderConsistentAcrossFormats() throws {
    let base = URL(string: "https://example.com/feed")!
    let guid = "stable-guid-42"

    let rss = """
    <?xml version="1.0"?><rss version="2.0"><channel>
      <title>T</title><link>https://example.com/</link>
      <item><title>X</title><guid>\(guid)</guid><link>https://example.com/x</link></item>
    </channel></rss>
    """
    let atom = """
    <?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom">
      <title>T</title><id>urn:feed</id><updated>2026-10-06T00:00:00Z</updated>
      <entry><title>X</title><id>\(guid)</id><updated>2026-10-06T00:00:00Z</updated>
      <link href="https://example.com/x"/></entry>
    </feed>
    """
    let json = """
    {"version":"https://jsonfeed.org/version/1","title":"T","items":[
      {"id":"\(guid)","url":"https://example.com/x","title":"X","content_text":"hi"}
    ]}
    """

    let rssLocal = try localID(of: client.parseFeed(data: Data(rss.utf8), sourceFeedURL: base))
    let atomLocal = try localID(of: client.parseFeed(data: Data(atom.utf8), sourceFeedURL: base))
    let jsonLocal = try localID(of: client.parseFeed(data: Data(json.utf8), sourceFeedURL: base))
    #expect(rssLocal == guid)
    #expect(atomLocal == guid)
    #expect(jsonLocal == guid)
  }

  @Test
  func hashFallbackIsStableAcrossCalls() {
    let date = Date(timeIntervalSince1970: 1_728_000_000)
    let a = ItemIdentity.hashFallback(title: "Hello", date: date)
    let b = ItemIdentity.hashFallback(title: "Hello", date: date)
    #expect(a == b)
    #expect(a.count == 16)
  }

  private func localID(of feed: NormalizedFeed) throws -> String {
    let id = try #require(feed.items.first?.id)
    let parts = id.split(separator: "|", maxSplits: 1)
    #expect(parts.count == 2)
    return String(parts[1])
  }
}

private struct UnusedTransport: HTTPTransport {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    Issue.record("parseFeed must not hit the network transport")
    throw URLError(.notConnectedToInternet)
  }
}
