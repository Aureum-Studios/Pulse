import FeedFetching
import Foundation
import OPMLService
import SwiftData
import SyncAvailability
import SyncStore
import SyncStoreFeedFetching
import SyncStoreOPML

#if canImport(os)
  import os
#endif

/// The app's first-run actions over the real library (AUR-70): `OnboardingActions.subscribe` and
/// `.importOPML` in production. Holds only the first-run rules; the library writes are SyncStore's
/// (``FeedSubscriptions``, `SyncStoreOPMLLibrary`).
///
/// - Subscribe: FeedFetching `subscribe` (scheme allowlist, fetch, parse or HTML discovery), then
///   ``FeedSubscriptions/insertFeedIfAbsent(_:in:)``. A feed that is already in the library counts
///   as success (a retry after a cancelled load re-subscribes it). A page advertising several feeds
///   subscribes the first one it lists: first run has no chooser (the in-app Add Feed flow will
///   offer one). Fetched items are dropped: ``firstRunDidEnd()`` refreshes the library through
///   `refreshNewFeeds` (AUR-74), which also covers OPML imports (never fetched here).
/// - First run ends once, however it ends (onboarding dismissed, or the gate skipped it because
///   the library already has feeds): the app calls ``firstRunDidEnd()``, which refreshes once if
///   the library has feeds at that moment (AUR-74, AUR-79).
/// - OPML: `OPMLService.importOPML` through `SyncStoreOPMLLibrary`. Succeeds when the file left at
///   least one of its feeds in the library (added or already there); throws ``ImportError/noFeeds``
///   otherwise, so the flow shows "Couldn’t load any feeds".
/// - `didChangeLibrary` is a synchronous notification after each write. The app hands sync a
///   fire-and-forget task from it: first run never waits for an iCloud round.
/// - `refreshNewFeeds` refreshes the library once when first run ends with feeds in it: added
///   here (AUR-74), synced while onboarding showed, or the reason the gate skipped onboarding
///   (AUR-79). The app runs one `RefreshCoordinator` pass with `.firstRunFinished`; it's
///   required, so a call site can't silently drop the refresh.
/// - `presence` answers "does the library have feeds?" (the gate's port, AUR-43); by default
///   ``LibrarySubscriptionPresence`` over `context`.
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
  private let presence: any SubscriptionPresenceChecking
  /// Whether first run already took its one refresh (AUR-74, AUR-79); set before it's awaited.
  private var didRefresh = false

  public init(
    context: ModelContext,
    client: FeedFetchingClient,
    refreshNewFeeds: @escaping @MainActor () async -> Void,
    didChangeLibrary: @escaping @MainActor () -> Void = {},
    presence: (any SubscriptionPresenceChecking)? = nil
  ) {
    self.context = context
    self.client = client
    self.refreshNewFeeds = refreshNewFeeds
    self.didChangeLibrary = didChangeLibrary
    self.presence = presence ?? LibrarySubscriptionPresence(context: context)
  }

  /// Call when first run ends: onboarding dismissed (load done or the flow's Skip), or the gate
  /// skipped it because the library already has feeds. If the library has feeds now (added here,
  /// synced while onboarding showed, e.g. after the gate timed out, or the reason the gate
  /// skipped), awaits `refreshNewFeeds` once so their items are stored right away: the launch
  /// refresh may have run against an emptier library (AUR-74, AUR-79). An empty library runs
  /// nothing. The library is read at this moment, not tracked. If the read fails it logs the
  /// error and refreshes anyway: over a library that has feeds that's the pass it needed; over an
  /// empty one it fetches nothing and runs the post-refresh step with an empty report, which is
  /// harmless. Skipping could leave the first home without items. In the app that is one
  /// `RefreshCoordinator` pass, so its rules apply: bounded
  /// concurrency, per-host permits, FeedHealth, joining a pass already running, the post-refresh
  /// step. At most one pass per first run: the flag is taken before the pass is awaited, so a
  /// second end during it doesn't start another (defence in depth: the presentation ends first
  /// run once). A feed a skipped load adds after this call may wait for the next refresh.
  public func firstRunDidEnd() async {
    guard !didRefresh, libraryMayHaveFeeds() else { return }
    didRefresh = true
    await refreshNewFeeds()
  }

  /// Whether the library holds a feed right now (the gate's question, AUR-43); `true` if the read
  /// fails.
  private func libraryMayHaveFeeds() -> Bool {
    do {
      return try presence.hasSubscriptions()
    } catch {
      Self.log("Library read failed; refreshing anyway", error)
      return true
    }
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

  #if canImport(os)
    private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "refresh")
  #endif

  private static func log(_ message: String, _ error: any Error) {
    #if canImport(os)
      logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
    #endif
  }
}
