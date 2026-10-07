import Foundation

/// Production `HTTPTransport` backed by `URLSession` with Pulse timeout defaults.
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
  /// Module-internal so tests can assert configuration via `@testable import`; not part of the public surface.
  let session: URLSession

  public init(session: URLSession? = nil) {
    if let session {
      self.session = session
    } else {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.timeoutIntervalForRequest = HTTPDefaults.requestTimeout
      configuration.timeoutIntervalForResource = HTTPDefaults.requestTimeout
      self.session = URLSession(configuration: configuration)
    }
  }

  public func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    let (data, response) = try await session.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    return HTTPTransportResponse(data: data, response: httpResponse)
  }
}
