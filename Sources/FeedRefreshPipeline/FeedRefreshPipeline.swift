import FeedFetching
import FeedHealth
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore

// Apple platforms only (SwiftData, FeedKit/CryptoKit). The production wiring of
// RefreshCoordinator: FeedFetching for the network, SyncStore for persistence.

/// FeedFetching's per-host limiter is the coordinator's permit (stories 98/99). Its existing
/// `withPermit(for:operation:)` already matches the requirement.
extension PerHostConcurrencyLimiter: RefreshPermitting {}

public enum FeedRefreshPipeline {
  /// Fetch/parse failures → FeedHealth class via FeedFetching's exhaustive mapping.
  @Sendable public static func classify(_ error: any Error) -> FeedFailureClass {
    if let fetchError = error as? FeedFetchError { return FeedFailureClass(fetchError) }
    if let mapped = try? FeedFetchError.mapTransportError(error) { return FeedFailureClass(mapped) }
    return .other
  }

  /// A coordinator over the real fetcher, store and per-host limiter.
  public static func makeCoordinator(
    container: ModelContainer,
    transport: any HTTPTransport = URLSessionHTTPTransport(),
    healthStore: any RefreshHealthStoring = InMemoryRefreshHealthStore(),
    maxConcurrentPerHost: Int = 2,
    configuration: RefreshCoordinator.Configuration = .init()
  ) -> RefreshCoordinator {
    let library = FeedLibraryWriter(modelContainer: container)
    let refresher = SyncStoreFeedRefresher(client: FeedFetchingClient(transport: transport), library: library)
    return RefreshCoordinator(
      feeds: { (try? await library.refreshFeeds()) ?? [] },
      refresher: refresher,
      healthStore: healthStore,
      configuration: configuration,
      classify: classify,
      permits: PerHostConcurrencyLimiter(maxConcurrentPerHost: maxConcurrentPerHost)
    )
  }
}

/// `FeedRefreshing` over FeedFetching + SyncStore: conditional GET with stored validators, parse
/// off the store's actor, then upsert. Any thrown error fails only this feed.
public struct SyncStoreFeedRefresher: FeedRefreshing {
  private let client: FeedFetchingClient
  private let library: FeedLibraryWriter

  public init(client: FeedFetchingClient, library: FeedLibraryWriter) {
    self.client = client
    self.library = library
  }

  public func refresh(_ feed: RefreshFeed) async throws {
    let validators = try await library.validators(for: feed.id)
    let result = try await client.fetch(url: feed.url, validators: validators)
    let merged = validators.mergingPreferring(result.validators)
    switch result.body {
    case .notModified:
      try await library.applyNotModified(feedID: feed.id, validators: merged, at: Date())
    case .bytes(let data):
      let parsed = try client.parseFeed(data: data, sourceFeedURL: feed.url)
      try await library.apply(parsed, feedID: feed.id, validators: merged, at: Date())
    }
  }
}

/// Background SwiftData writer for refresh results.
@ModelActor
public actor FeedLibraryWriter {
  public func refreshFeeds() throws -> [RefreshFeed] {
    try modelContext.fetch(FetchDescriptor<Feed>()).compactMap { feed in
      URL(string: feed.normalizedURL).map { RefreshFeed(id: feed.normalizedURL, url: $0) }
    }
  }

  public func validators(for feedID: String) throws -> CacheValidators {
    guard let feed = try row(feedID) else { return CacheValidators() }
    return CacheValidators(etag: feed.etag, lastModified: feed.lastModified)
  }

  public func applyNotModified(feedID: String, validators: CacheValidators, at now: Date) throws {
    guard let feed = try row(feedID) else { return }
    feed.etag = validators.etag
    feed.lastModified = validators.lastModified
    feed.lastSuccessfulFetch = now
    try modelContext.save()
  }

  public func apply(_ parsed: NormalizedFeed, feedID: String, validators: CacheValidators, at now: Date) throws {
    // Unsubscribed while fetching: drop the result.
    guard let feed = try row(feedID) else { return }
    feed.etag = validators.etag
    feed.lastModified = validators.lastModified
    feed.lastSuccessfulFetch = now
    if let title = parsed.title { feed.title = title }
    if let site = parsed.siteURL { feed.siteURL = site.absoluteString }
    if let icon = parsed.iconURL { feed.iconURL = icon.absoluteString }
    feed.format = StoredFeedFormat(rawValue: parsed.format.rawValue) ?? feed.format

    let ids = parsed.items.map(\.id)
    let existing = try modelContext.fetch(FetchDescriptor<Item>(predicate: #Predicate { ids.contains($0.id) }))
    let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for entry in parsed.items {
      if let item = byID[entry.id] {
        item.title = entry.title
        item.link = entry.link?.absoluteString
        item.author = entry.author
        item.published = entry.published
        item.updatedAt = entry.updated
        // A demoted (reference-only) item keeps its bounded form; retention owns that.
        if item.retentionStatus == .full {
          item.summary = entry.summary
          item.storeFullContent(html: entry.contentHTML, imageURL: entry.imageURL?.absoluteString)
        }
      } else {
        modelContext.insert(Item(
          id: entry.id, title: entry.title, link: entry.link?.absoluteString, author: entry.author,
          published: entry.published, updatedAt: entry.updated, summary: entry.summary,
          contentHTML: entry.contentHTML, imageURL: entry.imageURL?.absoluteString,
          firstSeenAt: now, feed: feed))
      }
    }
    try modelContext.save()
  }

  private func row(_ feedID: String) throws -> Feed? {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedID })
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }
}
