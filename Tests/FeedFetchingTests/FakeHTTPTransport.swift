import Foundation
import Testing
@testable import FeedFetching

/// Shared test double: maps request URL → response (or error) for multi-hop subscribe.
final class FakeHTTPTransport: HTTPTransport, @unchecked Sendable {
  private var responsesByURL: [String: HTTPTransportResponse] = [:]
  private var errorsByURL: [String: Error] = [:]
  private var defaultResponse: HTTPTransportResponse?
  private var defaultError: Error?

  private(set) var requests: [URLRequest] = []

  var lastRequest: URLRequest? { requests.last }
  var requestCount: Int { requests.count }
  var requestedURLs: [URL] { requests.compactMap(\.url) }

  init(response: HTTPTransportResponse) {
    self.defaultResponse = response
  }

  init(error: Error) {
    self.defaultError = error
  }

  init(responses: [URL: HTTPTransportResponse] = [:]) {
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
