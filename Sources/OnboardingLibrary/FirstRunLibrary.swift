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
///   offer one). Fetched items are dropped; the next refresh stores them.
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

  /// AUR-74 (not implemented yet).
  @discardableResult
  public func onboardingDidFinish() async -> RefreshReport? {
    nil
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
      didChangeLibrary()
    }
  }

  @discardableResult
  public func importOPML(_ data: Data) async throws -> OPMLImportSummary {
    let summary = try await OPMLService(store: SyncStoreOPMLLibrary(context: context)).importOPML(data)
    let inLibrary = summary.added > 0 || summary.skippedEntries.contains { $0.reason == .alreadySubscribed }
    if summary.added > 0 || summary.foldersCreated > 0 || summary.membershipsCreated > 0 {
      didChangeLibrary()
    }
    guard inLibrary else { throw ImportError.noFeeds }
    return summary
  }
}
