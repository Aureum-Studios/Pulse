import Foundation

/// Public entry point for feed fetching / parsing.
/// FeedKit stays behind the internal adapter — callers never import it.
public struct FeedFetchingClient: Sendable {
  private let transport: any HTTPTransport
  private let parser: FeedKitParserAdapter

  public init(transport: any HTTPTransport) {
    self.transport = transport
    self.parser = FeedKitParserAdapter()
  }

  /// Fetches bytes for `url` via the injected transport, applying Pulse defaults.
  public func fetch(url: URL) async throws -> HTTPTransportResponse {
    var request = URLRequest(url: url, timeoutInterval: HTTPDefaults.requestTimeout)
    request.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")
    return try await transport.data(for: request)
  }

  /// Parses feed bytes through the internal FeedKit adapter into a normalized model.
  /// - Parameter sourceFeedURL: The URL that was fetched; drives feed `id` and relative URL bases.
  public func parseFeed(data: Data, sourceFeedURL: URL) throws -> NormalizedFeed {
    try parser.parse(data: data, sourceFeedURL: sourceFeedURL)
  }
}
