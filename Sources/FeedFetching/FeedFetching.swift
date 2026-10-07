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

  /// Same normalization rules as `NormalizedFeed.id` / duplicate detection.
  public static func normalizedFeedURL(_ url: URL) -> String {
    FeedURLNormalizer.normalize(url)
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

  /// Subscribe to a pasted URL: direct feed, HTML alternate discovery, or typed error.
  ///
  /// - Parameters:
  ///   - url: User-pasted URL (feed or homepage).
  ///   - existingNormalizedFeedIDs: Already-subscribed feed identities (`NormalizedFeed.id`).
  ///     Checked before fetch and again after a successful parse.
  public func subscribe(
    to url: URL,
    existingNormalizedFeedIDs: Set<String> = []
  ) async throws -> SubscribeOutcome {
    guard url.scheme != nil, url.host != nil else {
      throw SubscribeError.invalidURL
    }

    let normalizedInput = FeedURLNormalizer.normalize(url)
    if existingNormalizedFeedIDs.contains(normalizedInput) {
      throw SubscribeError.duplicate(normalizedFeedURL: normalizedInput)
    }

    let response: HTTPTransportResponse
    do {
      response = try await fetch(url: url)
    } catch let error as SubscribeError {
      throw error
    } catch {
      throw SubscribeError.fetchFailed(error.localizedDescription)
    }

    if let feed = tryParseFeed(data: response.data, sourceFeedURL: url) {
      try throwIfDuplicate(feedID: feed.id, existing: existingNormalizedFeedIDs)
      return .resolved(feed)
    }

    let contentType = response.response.value(forHTTPHeaderField: "Content-Type")
    let isHTML = HTMLBodyDetector.looksLikeHTML(data: response.data, contentType: contentType)

    guard isHTML else {
      throw SubscribeError.notAFeed
    }

    let html = String(decoding: response.data, as: UTF8.self)
    let candidates = HTMLAlternateFeedDiscovery.discover(html: html, baseURL: url)

    switch candidates.count {
    case 0:
      throw SubscribeError.notAFeed
    case 1:
      return try await resolveSingleCandidate(
        candidates[0],
        existingNormalizedFeedIDs: existingNormalizedFeedIDs
      )
    default:
      return .choose(candidates)
    }
  }

  // MARK: - Private subscribe helpers

  private func tryParseFeed(data: Data, sourceFeedURL: URL) -> NormalizedFeed? {
    try? parseFeed(data: data, sourceFeedURL: sourceFeedURL)
  }

  private func throwIfDuplicate(feedID: String, existing: Set<String>) throws {
    if existing.contains(feedID) {
      throw SubscribeError.duplicate(normalizedFeedURL: feedID)
    }
  }

  private func resolveSingleCandidate(
    _ candidate: FeedCandidate,
    existingNormalizedFeedIDs: Set<String>
  ) async throws -> SubscribeOutcome {
    let normalizedCandidate = FeedURLNormalizer.normalize(candidate.url)
    if existingNormalizedFeedIDs.contains(normalizedCandidate) {
      throw SubscribeError.duplicate(normalizedFeedURL: normalizedCandidate)
    }

    let response: HTTPTransportResponse
    do {
      response = try await fetch(url: candidate.url)
    } catch let error as SubscribeError {
      throw error
    } catch {
      throw SubscribeError.fetchFailed(error.localizedDescription)
    }

    do {
      let feed = try parseFeed(data: response.data, sourceFeedURL: candidate.url)
      try throwIfDuplicate(feedID: feed.id, existing: existingNormalizedFeedIDs)
      return .resolved(feed)
    } catch let error as SubscribeError {
      throw error
    } catch {
      throw SubscribeError.parseFailed(error.localizedDescription)
    }
  }
}
