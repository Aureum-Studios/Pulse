import Foundation

/// Public entry point for feed fetching / parsing.
/// FeedKit stays behind the internal adapter — callers never import it.
public struct FeedFetchingClient: Sendable {
  private static let maxRedirects = 10

  private let transport: any HTTPTransport
  private let parser: FeedKitParserAdapter

  public init(transport: any HTTPTransport) {
    self.transport = transport
    self.parser = FeedKitParserAdapter()
  }

  /// Fetches `url` with optional conditional validators.
  ///
  /// Follows redirects in-process (max 10). Permanent URL changes (301/308) are
  /// reported via `FeedFetchResult.permanentURL` for SyncStore to persist later.
  public func fetch(
    url: URL,
    validators: CacheValidators? = nil
  ) async throws -> FeedFetchResult {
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

  /// Parses feed bytes through the internal FeedKit adapter into a normalized model.
  /// - Parameter sourceFeedURL: The URL that was fetched; drives feed `id` and relative URL bases.
  /// Parse failures are wrapped as `FeedFetchError.parse`.
  public func parseFeed(data: Data, sourceFeedURL: URL) throws -> NormalizedFeed {
    do {
      return try parser.parse(data: data, sourceFeedURL: sourceFeedURL)
    } catch let error as FeedFetchError {
      throw error
    } catch {
      throw FeedFetchError.parse(error.localizedDescription)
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

  /// Resolves a 3xx Location into the next hop URL.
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
    guard
      let location = transportResponse.response.value(forHTTPHeaderField: "Location"),
      let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL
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
