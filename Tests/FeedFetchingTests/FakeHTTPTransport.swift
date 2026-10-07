import Foundation
import Testing
@testable import FeedFetching

/// Shared test double supporting:
/// - queued responses / results / per-request handler (AUR-19 redirect & error tests)
/// - URL-keyed stubs (AUR-18 subscribe multi-hop tests)
final class FakeHTTPTransport: HTTPTransport, @unchecked Sendable {
  private var queued: [Result<HTTPTransportResponse, Error>] = []
  private let handler: (@Sendable (URLRequest) async throws -> HTTPTransportResponse)?
  private var responsesByURL: [String: HTTPTransportResponse] = [:]
  private var errorsByURL: [String: Error] = [:]
  private var defaultResponse: HTTPTransportResponse?
  private var defaultError: Error?

  private(set) var requests: [URLRequest] = []

  var lastRequest: URLRequest? { requests.last }
  var requestCount: Int { requests.count }
  var requestedURLs: [URL] { requests.compactMap(\.url) }

  init(response: HTTPTransportResponse) {
    self.queued = [.success(response)]
    self.handler = nil
    self.defaultResponse = response
  }

  init(error: Error) {
    self.handler = nil
    self.defaultError = error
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
    self.handler = handler
  }

  init(responses: [URL: HTTPTransportResponse] = [:]) {
    self.handler = nil
    for (url, response) in responses {
      responsesByURL[url.absoluteString] = response
    }
  }

  func stub(_ url: URL, response: HTTPTransportResponse) {
    responsesByURL[url.absoluteString] = response
    errorsByURL.removeValue(forKey: url.absoluteString)
  }

  func stub(_ url: URL, error: Error) {
    errorsByURL[url.absoluteString] = error
    responsesByURL.removeValue(forKey: url.absoluteString)
  }

  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    requests.append(request)

    if let handler {
      return try await handler(request)
    }

    if !queued.isEmpty {
      return try queued.removeFirst().get()
    }

    let key = request.url?.absoluteString
    if let key, let error = errorsByURL[key] {
      throw error
    }
    if let key, let response = responsesByURL[key] {
      return response
    }
    if let defaultError {
      throw defaultError
    }
    if let defaultResponse {
      return defaultResponse
    }

    Issue.record("FakeHTTPTransport: no stub for \(key ?? "<nil URL>")")
    throw URLError(.badURL)
  }
}

/// Transport that must never be called by parse-only tests.
struct UnusedTransport: HTTPTransport {
  func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    Issue.record("parseFeed must not hit the network transport")
    throw URLError(.notConnectedToInternet)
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

enum TestHTTPResponse {
  static func make(
    url: URL,
    data: Data,
    statusCode: Int = 200,
    contentType: String?
  ) -> HTTPTransportResponse {
    var headers: [String: String] = [:]
    if let contentType {
      headers["Content-Type"] = contentType
    }
    return HTTPTransportResponse(
      data: data,
      response: HTTPURLResponse(
        url: url,
        statusCode: statusCode,
        httpVersion: nil,
        headerFields: headers
      )!
    )
  }
}
