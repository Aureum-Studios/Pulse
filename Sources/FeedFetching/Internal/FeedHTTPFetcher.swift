import Foundation

/// Applies Pulse HTTP defaults and fetches via an injected transport.
struct FeedHTTPFetcher: Sendable {
  private let transport: any HTTPTransport

  init(transport: any HTTPTransport) {
    self.transport = transport
  }

  func fetch(url: URL) async throws -> HTTPTransportResponse {
    var request = URLRequest(url: url, timeoutInterval: HTTPDefaults.requestTimeout)
    request.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")
    return try await transport.data(for: request)
  }
}
