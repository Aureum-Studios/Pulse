import Foundation

/// Public entry point for feed fetching / parsing.
/// FeedKit stays behind the internal adapter — callers never import it.
///
/// Thin facade: wires transport defaults, the FeedKit parser, and subscribe orchestration.
/// Discovery, HTML sniffing, and subscribe outcome mapping live in dedicated collaborators.
public struct FeedFetchingClient: Sendable {
  private let fetcher: FeedHTTPFetcher
  private let parser: FeedKitParserAdapter
  private let subscribeOrchestrator: FeedSubscribeOrchestrator

  public init(transport: any HTTPTransport) {
    let fetcher = FeedHTTPFetcher(transport: transport)
    let parser = FeedKitParserAdapter()
    self.fetcher = fetcher
    self.parser = parser
    self.subscribeOrchestrator = FeedSubscribeOrchestrator(fetcher: fetcher, parser: parser)
  }

  /// Same normalization rules as `NormalizedFeed.id` / duplicate detection.
  public static func normalizedFeedURL(_ url: URL) -> String {
    FeedURLNormalizer.normalize(url)
  }

  /// Fetches `url` with optional conditional validators.
  ///
  /// Follows redirects in-process (max 10). Permanent URL changes (301/308) are
  /// reported via `FeedFetchResult.permanentURL` for SyncStore to persist later.
  public func fetch(
    url: URL,
    validators: CacheValidators? = nil
  ) async throws -> FeedFetchResult {
    try await fetcher.fetch(url: url, validators: validators)
  }

  /// Fetches bytes for `url` via the injected transport, applying Pulse defaults.
  ///
  /// Prefer `fetch(url:validators:)` when you need redirect / cache metadata.
  public func fetch(url: URL) async throws -> HTTPTransportResponse {
    try await fetcher.fetch(url: url)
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
    try await subscribeOrchestrator.subscribe(
      to: url,
      existingNormalizedFeedIDs: existingNormalizedFeedIDs
    )
  }
}
