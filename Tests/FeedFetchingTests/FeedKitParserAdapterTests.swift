import Foundation
import Testing
@testable import FeedFetching

struct FeedKitParserAdapterTests {
  @Test
  func parseFeedAcceptsTinyRSSFixture() throws {
    let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>Pulse RSS Fixture</title>
        <link>https://example.com/</link>
        <description>Tiny RSS for AUR-16</description>
        <item>
          <title>Hello</title>
          <link>https://example.com/hello</link>
        </item>
      </channel>
    </rss>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(rss.utf8))
    #expect(parsed.format == .rss)
    #expect(parsed.title == "Pulse RSS Fixture")
  }

  @Test
  func parseFeedAcceptsTinyAtomFixture() throws {
    let atom = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Pulse Atom Fixture</title>
      <link href="https://example.com/"/>
      <id>urn:uuid:aur-16-atom</id>
      <updated>2026-10-06T00:00:00Z</updated>
      <entry>
        <title>Hello</title>
        <id>urn:uuid:aur-16-entry</id>
        <updated>2026-10-06T00:00:00Z</updated>
      </entry>
    </feed>
    """
    let client = FeedFetchingClient(transport: UnusedTransport())
    let parsed = try client.parseFeed(data: Data(atom.utf8))
    #expect(parsed.format == .atom)
    #expect(parsed.title == "Pulse Atom Fixture")
  }
}

/// Transport that must never be called by parse-only tests.
private struct UnusedTransport: HTTPTransport {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    Issue.record("parseFeed must not hit the network transport")
    throw URLError(.notConnectedToInternet)
  }
}
