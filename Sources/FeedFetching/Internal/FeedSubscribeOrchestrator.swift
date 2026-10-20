import Foundation
import WebLink

/// Owns paste-URL subscribe flow: duplicate policy, direct parse, HTML discovery routing,
/// and single-candidate follow-up. Mapping to `SubscribeOutcome` / `SubscribeError` lives here.
struct FeedSubscribeOrchestrator: Sendable {
  private let fetcher: FeedHTTPFetcher
  private let parser: FeedKitParserAdapter

  init(fetcher: FeedHTTPFetcher, parser: FeedKitParserAdapter) {
    self.fetcher = fetcher
    self.parser = parser
  }

  func subscribe(
    to url: URL,
    existingNormalizedFeedIDs: Set<String>
  ) async throws -> SubscribeOutcome {
    // http(s) with a host only (AUR-70): never hand `file:`, `ftp:` etc. to the transport.
    guard WebURLPolicy.isWebURL(url) else {
      throw SubscribeError.invalidURL
    }

    let normalizedInput = FeedURLNormalizer.normalize(url)
    if existingNormalizedFeedIDs.contains(normalizedInput) {
      throw SubscribeError.duplicate(normalizedFeedURL: normalizedInput)
    }

    let response: HTTPTransportResponse
    do {
      response = try await fetcher.fetch(url: url)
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

  // MARK: - Private

  private func tryParseFeed(data: Data, sourceFeedURL: URL) -> NormalizedFeed? {
    try? parser.parse(data: data, sourceFeedURL: sourceFeedURL)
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
      response = try await fetcher.fetch(url: candidate.url)
    } catch let error as SubscribeError {
      throw error
    } catch {
      throw SubscribeError.fetchFailed(error.localizedDescription)
    }

    do {
      let feed = try parser.parse(data: response.data, sourceFeedURL: candidate.url)
      try throwIfDuplicate(feedID: feed.id, existing: existingNormalizedFeedIDs)
      return .resolved(feed)
    } catch let error as SubscribeError {
      throw error
    } catch {
      throw SubscribeError.parseFailed(error.localizedDescription)
    }
  }
}
