import Foundation

/// Subscription data OPML can carry. Identity is `normalizedURL` (same rules as feed dedupe).
public struct OPMLFeed: Hashable, Sendable {
  /// Normalized feed URL: identity, dedupe key, and the `xmlUrl` written on export.
  public var normalizedURL: String
  /// Feed-provided title (or the placeholder name from an imported OPML file).
  public var title: String?
  /// User-provided display name that overrides `title`.
  public var customTitle: String?
  /// Website URL (`htmlUrl`).
  public var siteURL: String?

  public init(
    normalizedURL: String,
    title: String? = nil,
    customTitle: String? = nil,
    siteURL: String? = nil
  ) {
    self.normalizedURL = normalizedURL
    self.title = title
    self.customTitle = customTitle
    self.siteURL = siteURL
  }

  /// Name shown to the user: custom title, then feed title, then the URL.
  public var displayName: String {
    customTitle ?? title ?? normalizedURL
  }
}

/// Point-in-time view of the library used for import dedupe and for export.
///
/// Folders are **flat** named tags with a many-to-many relationship to feeds (SyncStore's
/// `Folder`). There is no folder hierarchy at the seam.
public struct OPMLLibrarySnapshot: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public var feed: OPMLFeed
    /// Names of the folders containing this feed. Empty = not filed.
    public var folders: [String]

    public init(feed: OPMLFeed, folders: [String] = []) {
      self.feed = feed
      self.folders = folders
    }
  }

  /// Subscriptions in store order (export order).
  public var feeds: [Entry]
  /// Folder names in store (sort) order, including empty folders (export order).
  public var folders: [String]

  public init(feeds: [Entry] = [], folders: [String] = []) {
    self.feeds = feeds
    self.folders = folders
  }
}

/// Result of `OPMLLibraryStore.insertFeedIfAbsent(_:)`.
public enum OPMLInsertResult: Equatable, Sendable {
  case inserted
  /// A feed with the same normalized URL already existed; it was left unchanged.
  case alreadyExists
}

/// The narrow persistence seam OPMLService imports into and exports from.
///
/// Foundation-only so OPMLService builds everywhere (including Linux CI). The app's conformer is
/// `SyncStoreOPMLLibrary` in the `SyncStoreOPML` target (SwiftData, Apple platforms only); tests
/// and previews use ``InMemoryOPMLLibraryStore``. Requirements are `async` so a `@MainActor`,
/// `ModelContext`-backed conformer can satisfy them.
///
/// Folders are flat names. OPMLService owns the nested-outline → flat-folder rule and folder-name
/// matching (case- and whitespace-insensitive against ``librarySnapshot()``), and it only calls the
/// write methods for things the snapshot shows are missing, so a re-import makes no writes.
/// Conformers may still defensively treat names case-insensitively.
public protocol OPMLLibraryStore: Sendable {
  /// Current subscriptions, folders, and memberships.
  func librarySnapshot() async throws -> OPMLLibrarySnapshot

  /// Inserts `feed` keyed by `feed.normalizedURL`. Must never overwrite an existing feed
  /// (local edits win over imported data), which is what makes re-import idempotent.
  func insertFeedIfAbsent(_ feed: OPMLFeed) async throws -> OPMLInsertResult

  /// Creates a folder called `name` if none exists. Returns `true` if a folder was created.
  @discardableResult
  func ensureFolder(named name: String) async throws -> Bool

  /// Adds the feed to the folder called `name` (no-op if already a member).
  /// Returns `true` if a new membership was created. May throw if either doesn't exist.
  @discardableResult
  func linkFeed(normalizedURL: String, toFolderNamed name: String) async throws -> Bool
}
