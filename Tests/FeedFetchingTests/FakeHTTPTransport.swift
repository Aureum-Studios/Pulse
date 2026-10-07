import Foundation
@testable import FeedFetching

/// Test double: queued responses and/or a per-request handler (redirect chains, errors).
final class FakeHTTPTransport: HTTPTransport, @unchecked Sendable {
  private var queued: [Result<HTTPTransportResponse, Error>]
  private let handler: (@Sendable (URLRequest) async throws -> HTTPTransportResponse)?
  private(set) var requests: [URLRequest] = []

  var lastRequest: URLRequest? { requests.last }

  init(response: HTTPTransportResponse) {
    self.queued = [.success(response)]
    self.handler = nil
  }

  init(responses: [HTTPTransportResponse]) {
    self.queued = responses.map { .success($0) }
    self.handler = nil
  }

  init(results: [Result<HTTPTransportResponse, Error>]) {
    self.queued = results
    self.handler = nil
  }

  init(handler: @escaping @Sendable (URLRequest) async throws -> HTTPTransportResponse) {
    self.queued = []
    self.handler = handler
  }

  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    requests.append(request)
    if let handler {
      return try await handler(request)
    }
    guard !queued.isEmpty else {
      throw URLError(.badServerResponse)
    }
    return try queued.removeFirst().get()
  }
}

enum FakeHTTPHelpers {
  static func response(
    url: URL,
    status: Int,
    headers: [String: String]? = nil,
    body: Data = Data()
  ) -> HTTPTransportResponse {
    HTTPTransportResponse(
      data: body,
      response: HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: headers
      )!
    )
  }
}
