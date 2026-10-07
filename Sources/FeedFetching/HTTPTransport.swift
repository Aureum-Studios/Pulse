import Foundation

/// Response envelope returned by an `HTTPTransport`.
public struct HTTPTransportResponse: Sendable {
  public let data: Data
  public let response: HTTPURLResponse

  public init(data: Data, response: HTTPURLResponse) {
    self.data = data
    self.response = response
  }
}

/// Narrow transport seam so tests can inject a fake without touching URLSession.
public protocol HTTPTransport: Sendable {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse
}
