import Foundation
import Testing
@testable import FeedFetching

struct HTTPTransportTests {
  @Test
  func fakeTransportIsInjectable() async throws {
    let expectedURL = URL(string: "https://example.com/feed.xml")!
    let expectedData = Data("payload".utf8)
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(
        url: expectedURL,
        status: 200,
        headers: ["Content-Type": "application/rss+xml"],
        body: expectedData
      )
    )

    let client = FeedFetchingClient(transport: fake)
    let result = try await client.fetch(url: expectedURL)

    #expect(result.body == .bytes(expectedData))
    #expect(result.response.statusCode == 200)
    #expect(result.requestURL == expectedURL)
    #expect(result.finalURL == expectedURL)
    #expect(result.permanentURL == nil)
    #expect(fake.lastRequest?.url == expectedURL)
    #expect(fake.lastRequest?.value(forHTTPHeaderField: "User-Agent") == HTTPDefaults.userAgent)
  }

  @Test
  func defaultsExposeDescriptiveUserAgentAndTimeout() {
    #expect(HTTPDefaults.userAgent.contains("Pulse"))
    #expect(HTTPDefaults.userAgent.contains("studios.aureum.pulse"))
    #expect(HTTPDefaults.requestTimeout == 30)
  }

  @Test
  func urlSessionHTTPTransportAppliesTimeout() {
    let transport = URLSessionHTTPTransport()
    #expect(transport.session.configuration.timeoutIntervalForRequest == HTTPDefaults.requestTimeout)
  }
}
