import FeedFetching
import FeedHealth
import Foundation
import RefreshCoordinator
import SwiftData
import SyncStore
import SyncStoreFeedFetching

// Apple platforms only (SwiftData, FeedKit/CryptoKit). Composition of RefreshCoordinator:
// FeedFetching for the network, SyncStore's `FeedLibraryWriting` for persistence.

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

  /// A coordinator over the real fetcher, SwiftData store and per-host limiter. After each
  /// finished refresh it runs retention, updates the unread badge and hands off to widgets (AUR-38).
  /// The app passes `PostRefreshDependencies.app()`; the default sets no badge, so package tests
  /// never touch UNUserNotificationCenter (it requires an app bundle).
  public static func makeCoordinator(
    container: ModelContainer,
    transport: any HTTPTransport = URLSessionHTTPTransport(),
    healthStore: any RefreshHealthStoring = InMemoryRefreshHealthStore(),
    maxConcurrentPerHost: Int = 2,
    configuration: RefreshCoordinator.Configuration = .init(),
    now: @escaping @Sendable () -> Date = { Date() },
    postRefresh: PostRefreshDependencies = PostRefreshDependencies()
  ) -> RefreshCoordinator {
    let library = FeedLibraryWriter(modelContainer: container)
    let step = PostRefreshStep(
      maintenance: PostRefreshMaintenance(modelContainer: container),
      badge: postRefresh.badge, widgets: postRefresh.widgets, now: now)
    // AUR-41: the last-refresh recorder runs after the step when the caller supplies a store.
    let afterRefresh: any RefreshCompletionHandling =
      postRefresh.lastRefresh.map {
        RefreshCompletionSequence([step, LastRefreshRecorder(store: $0, now: now)])
      } ?? step
    let refresher = SyncStoreFeedRefresher(
      client: FeedFetchingClient(transport: transport), library: library, now: now)
    return RefreshCoordinator(
      feeds: { await refresher.subscribedFeeds() },
      refresher: refresher,
      healthStore: healthStore,
      configuration: configuration,
      classify: classify,
      permits: PerHostConcurrencyLimiter(maxConcurrentPerHost: maxConcurrentPerHost),
      now: now,
      afterRefresh: afterRefresh
    )
  }
}

/// `FeedRefreshing` over FeedFetching + SyncStore: conditional GET with stored validators,
/// parse, then hand SyncStore-native content to the library. Any thrown error fails only this feed.
public struct SyncStoreFeedRefresher: FeedRefreshing {
  private let client: FeedFetchingClient
  private let library: any FeedLibraryWriting
  private let now: @Sendable () -> Date

  public init(
    client: FeedFetchingClient, library: any FeedLibraryWriting,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.client = client
    self.library = library
    self.now = now
  }

  /// Every subscribed feed whose identity is a fetchable URL.
  public func subscribedFeeds() async -> [RefreshFeed] {
    let ids = (try? await library.subscribedFeedIDs()) ?? []
    return ids.compactMap { id in URL(string: id).map { RefreshFeed(id: id, url: $0) } }
  }

  public func refresh(_ feed: RefreshFeed) async throws {
    let stored = try await library.validators(for: feed.id)
    let validators = CacheValidators(etag: stored.etag, lastModified: stored.lastModified)
    let result = try await client.fetch(url: feed.url, validators: validators)
    let merged = validators.mergingPreferring(result.validators)
    let toStore = StoredValidators(etag: merged.etag, lastModified: merged.lastModified)
    switch result.body {
    case .notModified:
      try await library.applyNotModified(feedID: feed.id, validators: toStore, at: now())
    case .bytes(let data):
      let parsed = try client.parseFeed(data: data, sourceFeedURL: feed.url)
      try await library.apply(Self.content(parsed), feedID: feed.id, validators: toStore, at: now())
    }
  }

  static func content(_ feed: NormalizedFeed) -> FeedRefreshContent {
    FeedRefreshContent(
      title: feed.title,
      siteURL: feed.siteURL?.absoluteString,
      iconURL: feed.iconURL?.absoluteString,
      format: StoredFeedFormat(feed.format),
      entries: feed.items.map {
        FeedRefreshContent.Entry(
          id: $0.id, title: $0.title, link: $0.link?.absoluteString, author: $0.author,
          published: $0.published, updatedAt: $0.updated, summary: $0.summary,
          contentHTML: $0.contentHTML, imageURL: $0.imageURL?.absoluteString)
      })
  }
}
