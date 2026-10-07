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
      var request = URLRequest(url: currentURL, timeoutInterval: HTTPDefaults.requestTimeout)
      request.setValue(HTTPDefaults.userAgent, forHTTPHeaderField: "User-Agent")
      validators?.apply(to: &request)

      let transportResponse: HTTPTransportResponse
      do {
        transportResponse = try await transport.data(for: request)
      } catch {
        throw try FeedFetchError.mapTransportError(error)
      }

      let status = transportResponse.response.statusCode
      let responseValidators = CacheValidators.extracting(from: transportResponse.response)

      if status == 304 {
        let merged = (validators ?? CacheValidators()).mergingPreferring(responseValidators)
        return FeedFetchResult(
          body: .notModified,
          response: transportResponse.response,
          requestURL: url,
          finalURL: currentURL,
          permanentURL: permanentURL,
          validators: merged
        )
      }

      if (300..<400).contains(status) {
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
        currentURL = nextURL
        continue
      }

      guard (200..<300).contains(status) else {
        throw FeedFetchError.httpStatus(status)
      }

      return FeedFetchResult(
        body: .bytes(transportResponse.data),
        response: transportResponse.response,
        requestURL: url,
        finalURL: currentURL,
        permanentURL: permanentURL,
        validators: responseValidators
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
}
