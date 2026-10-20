import FeedFetching
import Foundation
import OPMLService
import SwiftData
import SyncStore
import SyncStoreOPML

/// The app's first-run actions over the real library (AUR-70): `OnboardingActions.subscribe` and
/// `.importOPML` in production.
///
/// - Subscribe: FeedFetching `subscribe` (scheme allowlist, fetch, parse or HTML discovery), then
///   a `Feed` row in SyncStore. A feed that is already in the library counts as success (a retry
///   after a cancelled load re-subscribes it). A page advertising several feeds subscribes the
///   first one it lists: first run has no chooser (the in-app Add Feed flow will offer one).
///   Items arrive with the next refresh.
/// - OPML: `OPMLService.importOPML` through `SyncStoreOPMLLibrary`. Succeeds when the file left at
///   least one of its feeds in the library (added or already there); throws ``ImportError/noFeeds``
///   otherwise, so the flow shows "Couldn’t load any feeds".
/// - `didChangeLibrary` runs after each write (the app captures it for sync).
@MainActor
public final class FirstRunLibrary {
  public enum ImportError: Error, Sendable, Equatable {
    /// The file parsed but none of its entries is a usable feed.
    case noFeeds
  }

  private let context: ModelContext
  private let client: FeedFetchingClient
  private let didChangeLibrary: @MainActor () async -> Void

  public init(
    context: ModelContext,
    client: FeedFetchingClient,
    didChangeLibrary: @escaping @MainActor () async -> Void = {}
  ) {
    self.context = context
    self.client = client
    self.didChangeLibrary = didChangeLibrary
  }

  public func subscribe(_ url: URL) async throws {
    let feed: NormalizedFeed
    do {
      switch try await client.subscribe(to: url, existingNormalizedFeedIDs: try subscribedIDs()) {
      case .resolved(let resolved):
        feed = resolved
      case .choose(let candidates):
        guard case .resolved(let resolved) = try await client.subscribe(
          to: candidates[0].url, existingNormalizedFeedIDs: try subscribedIDs())
        else { throw SubscribeError.notAFeed }
        feed = resolved
      }
    } catch SubscribeError.duplicate {
      return
    }
    // Re-checked after the fetch: the library may have gained it meanwhile (e.g. a sync round).
    guard try !subscribedIDs().contains(feed.id) else { return }
    context.insert(
      Feed(
        normalizedURL: feed.id,
        title: feed.title,
        siteURL: feed.siteURL?.absoluteString,
        iconURL: feed.iconURL?.absoluteString,
        format: StoredFeedFormat(rawValue: feed.format.rawValue) ?? .rss
      ))
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    await didChangeLibrary()
  }

  @discardableResult
  public func importOPML(_ data: Data) async throws -> OPMLImportSummary {
    let summary = try await OPMLService(store: SyncStoreOPMLLibrary(context: context)).importOPML(data)
    let inLibrary = summary.added > 0 || summary.skippedEntries.contains { $0.reason == .alreadySubscribed }
    if summary.added > 0 || summary.foldersCreated > 0 || summary.membershipsCreated > 0 {
      await didChangeLibrary()
    }
    guard inLibrary else { throw ImportError.noFeeds }
    return summary
  }

  private func subscribedIDs() throws -> Set<String> {
    Set(try context.fetch(FetchDescriptor<Feed>()).map(\.normalizedURL))
  }
}

