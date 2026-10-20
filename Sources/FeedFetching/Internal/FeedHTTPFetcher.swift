import Foundation
import WebLink

/// Applies Pulse HTTP defaults, conditional GET, and in-process redirect following.
struct FeedHTTPFetcher: Sendable {
  private static let maxRedirects = 10

  private let transport: any HTTPTransport

  init(transport: any HTTPTransport) {
    self.transport = transport
  }

  /// Fetches `url` with optional conditional validators.
  ///
  /// Follows redirects in-process (max 10). Permanent URL changes (301/308) are
  /// reported via `FeedFetchResult.permanentURL` for SyncStore to persist later.
  func fetch(
    url: URL,
    validators: CacheValidators? = nil
  ) async throws -> FeedFetchResult {
    // Same rule as every redirect hop: callers other than subscribe (refresh, OPML) get it too.
    guard WebURLPolicy.isWebURL(url) else { throw FeedFetchError.other("Unsupported URL") }
    var currentURL = url
    var permanentURL: URL?
    var redirectCount = 0

    while true {
      let request = makeRequest(url: currentURL, validators: validators)
      let transportResponse = try await performRequest(request)
      let status = transportResponse.response.statusCode

      if status == 304 {
        return makeNotModifiedResult(
          originalURL: url,
          currentURL: currentURL,
          permanentURL: permanentURL,
          transportResponse: transportResponse,
          requestValidators: validators
        )
      }

      if (300..<400).contains(status) {
        currentURL = try resolveRedirect(
          status: status,
          transportResponse: transportResponse,
          currentURL: currentURL,
          redirectCount: &redirectCount,
          permanentURL: &permanentURL
        )
        continue
      }

      guard (200..<300).contains(status) else {
        throw FeedFetchError.httpStatus(status)
      }

      return makeSuccessResult(
        originalURL: url,
        currentURL: currentURL,
        permanentURL: permanentURL,
        transportResponse: transportResponse
      )
    }
  }

  /// Simple bytes fetch for subscribe / callers that only need `HTTPTransportResponse`.
  ///
  /// Implemented via the rich fetch (so redirects still work under the
  /// redirect-refusing URLSession). A bare 304 without validators is treated as
  /// an error so subscribe does not silently succeed with empty bytes.
  func fetch(url: URL) async throws -> HTTPTransportResponse {
    let result = try await fetch(url: url, validators: nil)
    switch result.body {
    case .bytes(let data):
      return HTTPTransportResponse(data: data, response: result.response)
    case .notModified:
      throw FeedFetchError.httpStatus(304)
    }
  }

  // MARK: - Fetch helpers

  private func makeRequest(url: URL, validators: CacheValidators?) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: HTTPDefaults.requestTimeout)
    request.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")
    validators?.apply(to: &request)
    return request
  }

  private func performRequest(_ request: URLRequest) async throws -> HTTPTransportResponse {
    do {
      return try await transport.data(for: request)
    } catch {
      throw try FeedFetchError.mapTransportError(error)
    }
  }

  /// Resolves a 3xx Location into the next hop URL (http/https only).
  /// Updates `permanentURL` on 301/308; enforces `maxRedirects`.
  private func resolveRedirect(
    status: Int,
    transportResponse: HTTPTransportResponse,
    currentURL: URL,
    redirectCount: inout Int,
    permanentURL: inout URL?
  ) throws -> URL {
    redirectCount += 1
    if redirectCount > Self.maxRedirects {
      throw FeedFetchError.httpStatus(status)
    }
    // Only http(s) hops (AUR-70): a server can't redirect the client to a local file etc., can't
    // downgrade https to http, and can't make the client send credentials it put in the URL.
    guard
      let location = transportResponse.response.value(forHTTPHeaderField: "Location"),
      let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL,
      WebURLPolicy.isWebURL(nextURL),
      !(currentURL.scheme?.lowercased() == "https" && nextURL.scheme?.lowercased() == "http"),
      nextURL.user == nil, nextURL.password == nil
    else {
      throw FeedFetchError.httpStatus(status)
    }
    if status == 301 || status == 308 {
      permanentURL = nextURL
    }
    return nextURL
  }

  private func makeNotModifiedResult(
    originalURL: URL,
    currentURL: URL,
    permanentURL: URL?,
    transportResponse: HTTPTransportResponse,
    requestValidators: CacheValidators?
  ) -> FeedFetchResult {
    let responseValidators = CacheValidators.extracting(from: transportResponse.response)
    let merged = (requestValidators ?? CacheValidators()).mergingPreferring(responseValidators)
    return FeedFetchResult(
      body: .notModified,
      response: transportResponse.response,
      requestURL: originalURL,
      finalURL: currentURL,
      permanentURL: permanentURL,
      validators: merged
    )
  }

  private func makeSuccessResult(
    originalURL: URL,
    currentURL: URL,
    permanentURL: URL?,
    transportResponse: HTTPTransportResponse
  ) -> FeedFetchResult {
    let responseValidators = CacheValidators.extracting(from: transportResponse.response)
    return FeedFetchResult(
      body: .bytes(transportResponse.data),
      response: transportResponse.response,
      requestURL: originalURL,
      finalURL: currentURL,
      permanentURL: permanentURL,
      validators: responseValidators
    )
  }
}
