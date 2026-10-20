import FeedFetching
import Foundation
import OPMLService
import RefreshCoordinator
import SwiftData
import SyncStore
import SyncStoreFeedFetching
import SyncStoreOPML

/// The app's first-run actions over the real library (AUR-70): `OnboardingActions.subscribe` and
/// `.importOPML` in production. Holds only the first-run rules; the library writes are SyncStore's
/// (``FeedSubscriptions``, `SyncStoreOPMLLibrary`).
///
/// - Subscribe: FeedFetching `subscribe` (scheme allowlist, fetch, parse or HTML discovery), then
///   ``FeedSubscriptions/insertFeedIfAbsent(_:in:)``. A feed that is already in the library counts
///   as success (a retry after a cancelled load re-subscribes it). A page advertising several feeds
///   subscribes the first one it lists: first run has no chooser (the in-app Add Feed flow will
///   offer one). Fetched items are dropped: ``onboardingDidFinish()`` refreshes the new feeds
///   through `RefreshCoordinator` (AUR-74), which also covers OPML imports (never fetched here).
/// - OPML: `OPMLService.importOPML` through `SyncStoreOPMLLibrary`. Succeeds when the file left at
///   least one of its feeds in the library (added or already there); throws ``ImportError/noFeeds``
///   otherwise, so the flow shows "Couldn’t load any feeds".
/// - `didChangeLibrary` is a synchronous notification after each write. The app hands sync a
///   fire-and-forget task from it: first run never waits for an iCloud round.
@MainActor
public final class FirstRunLibrary {
  public enum ImportError: Error, Sendable, Equatable {
    /// The file parsed but none of its entries is a usable feed.
    case noFeeds
  }

  private let context: ModelContext
  private let client: FeedFetchingClient
  private let didChangeLibrary: @MainActor () -> Void
  private let refresh: RefreshCoordinator?

  public init(
    context: ModelContext,
    client: FeedFetchingClient,
    refresh: RefreshCoordinator? = nil,
    didChangeLibrary: @escaping @MainActor () -> Void = {}
  ) {
    self.context = context
    self.client = client
    self.refresh = refresh
    self.didChangeLibrary = didChangeLibrary
  }

  /// Whether this first run added at least one feed that wasn't in the library (AUR-74).
  public private(set) var addedFeeds = false

  /// Call once first-run onboarding finished (any way: load done or Skip). If it added at least
  /// one new feed, runs one `.firstRunFinished` refresh pass so the new feeds' items are stored
  /// right away (AUR-74); otherwise (Skip with nothing added, only feeds already in the library,
  /// no coordinator) does nothing and returns `nil`. The pass goes through `RefreshCoordinator`,
  /// so its rules apply: bounded concurrency, per-host permits, FeedHealth, joining a pass already
  /// running, the post-refresh step. A feed a skipped load adds after this call waits for the
  /// next refresh.
  @discardableResult
  public func onboardingDidFinish() async -> RefreshReport? {
    guard addedFeeds, let refresh else { return nil }
    addedFeeds = false
    return await refresh.refresh(.firstRunFinished)
  }

  public func subscribe(_ url: URL) async throws {
    let existing = try FeedSubscriptions.subscribedFeedIDs(in: context)
    let feed: NormalizedFeed
    do {
      switch try await client.subscribe(to: url, existingNormalizedFeedIDs: existing) {
      case .resolved(let resolved):
        feed = resolved
      case .choose(let candidates):
        guard case .resolved(let resolved) = try await client.subscribe(
          to: candidates[0].url, existingNormalizedFeedIDs: existing)
        else { throw SubscribeError.notAFeed }
        feed = resolved
      }
    } catch SubscribeError.duplicate {
      return
    }
    if try FeedSubscriptions.insertFeedIfAbsent(SubscribedFeed(feed), in: context) {
      addedFeeds = true
      didChangeLibrary()
    }
  }

  @discardableResult
  public func importOPML(_ data: Data) async throws -> OPMLImportSummary {
    let summary = try await OPMLService(store: SyncStoreOPMLLibrary(context: context)).importOPML(data)
    let inLibrary = summary.added > 0 || summary.skippedEntries.contains { $0.reason == .alreadySubscribed }
    if summary.added > 0 { addedFeeds = true }
    if summary.added > 0 || summary.foldersCreated > 0 || summary.membershipsCreated > 0 {
      didChangeLibrary()
    }
    guard inLibrary else { throw ImportError.noFeeds }
    return summary
  }
}
