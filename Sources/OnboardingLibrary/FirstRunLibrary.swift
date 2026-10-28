import FeedFetching
import Foundation
import OPMLService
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
///   offer one). Fetched items are dropped: ``onboardingDidFinish()`` refreshes the library
///   through `refreshNewFeeds` (AUR-74), which also covers OPML imports (never fetched here).
/// - First run ends one of two ways, each with its own entry point: ``onboardingDidFinish()``
///   (onboarding dismissed; refreshes if it added feeds or the library isn't empty, AUR-74,
///   AUR-79) or
///   ``firstRunSkippedForExistingLibrary()`` (the gate skipped onboarding because the library
///   already has feeds; always refreshes, AUR-79). Together they refresh at most once.
/// - OPML: `OPMLService.importOPML` through `SyncStoreOPMLLibrary`. Succeeds when the file left at
///   least one of its feeds in the library (added or already there); throws ``ImportError/noFeeds``
///   otherwise, so the flow shows "Couldn’t load any feeds".
/// - `didChangeLibrary` is a synchronous notification after each write. The app hands sync a
///   fire-and-forget task from it: first run never waits for an iCloud round.
/// - `refreshNewFeeds` refreshes the library once when first run ends with feeds in it: added
///   here (AUR-74), synced while onboarding showed, or the reason the gate skipped onboarding
///   (AUR-79). The app
///   runs one `RefreshCoordinator` pass with `.firstRunFinished`; it's required, so a call site
///   can't silently drop the refresh.
@MainActor
public final class FirstRunLibrary {
  public enum ImportError: Error, Sendable, Equatable {
    /// The file parsed but none of its entries is a usable feed.
    case noFeeds
  }

  private let context: ModelContext
  private let client: FeedFetchingClient
  private let didChangeLibrary: @MainActor () -> Void
  private let refreshNewFeeds: @MainActor () async -> Void
  /// Whether this first run added at least one feed that wasn't in the library (AUR-74).
  private var addedFeeds = false
  /// Whether first run already took its one refresh (AUR-74, AUR-79). Set before awaiting it, so
  /// a second end of first run during the refresh doesn't start another. Defence in depth: the
  /// presentation ends first run once.
  private var didRefresh = false

  public init(
    context: ModelContext,
    client: FeedFetchingClient,
    refreshNewFeeds: @escaping @MainActor () async -> Void,
    didChangeLibrary: @escaping @MainActor () -> Void = {}
  ) {
    self.context = context
    self.client = client
    self.refreshNewFeeds = refreshNewFeeds
    self.didChangeLibrary = didChangeLibrary
  }

  /// Call once first-run onboarding was dismissed (load done or the flow's Skip). If it added at
  /// least one new feed, or the library isn't empty now (e.g. sync delivered a library after the
  /// gate timed out and onboarding showed; AUR-79, PQ1), awaits `refreshNewFeeds` once so the
  /// feeds' items are stored right away (AUR-74): the launch refresh may have run against an
  /// emptier library. An empty library with nothing added does nothing. The library is read at
  /// this moment, not tracked; if the read fails it refreshes anyway (a pass over an empty
  /// library is a no-op). In the app that is one `RefreshCoordinator` pass, so its rules apply:
  /// bounded concurrency, per-host permits, FeedHealth, joining a pass already running, the
  /// post-refresh step. A feed a skipped load adds after this call may wait for the next refresh.
  public func onboardingDidFinish() async {
    guard addedFeeds || libraryMayHaveFeeds() else { return }
    await refreshOnce()
  }

  /// Whether the library holds a feed right now (the gate's question, AUR-43); `true` if unknown.
  private func libraryMayHaveFeeds() -> Bool {
    (try? LibraryQueries.hasSubscriptions(in: context)) ?? true
  }

  /// Call once the gate skipped onboarding because the library already has feeds (AUR-79).
  /// Nothing was added here, but the launch refresh may have run before sync delivered them, so
  /// it awaits `refreshNewFeeds` once, with the same rules as ``onboardingDidFinish()``.
  public func firstRunSkippedForExistingLibrary() async {
    await refreshOnce()
  }

  /// The one first-run refresh, shared by both ways first run ends.
  private func refreshOnce() async {
    guard !didRefresh else { return }
    didRefresh = true
    await refreshNewFeeds()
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
