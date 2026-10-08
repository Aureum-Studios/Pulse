import Foundation

/// A folder (tag) location expressed as the chain of folder names from the root.
///
/// `["Tech", "Swift"]` is a `Swift` folder nested inside `Tech`. The empty path is the root
/// and is never stored as a folder. Paths keep OPML nesting intact at the seam; a store that
/// only supports flat folders decides how to map them (e.g. leaf name or joined name).
public struct OPMLFolderPath: Hashable, Sendable, CustomStringConvertible, ExpressibleByArrayLiteral {
  public let components: [String]

  public init(_ components: [String]) {
    self.components = components
  }

  public init(arrayLiteral elements: String...) {
    self.components = elements
  }

  public static let root = OPMLFolderPath([])

  public var isRoot: Bool { components.isEmpty }
  public var name: String? { components.last }
  public var depth: Int { components.count }

  public var parent: OPMLFolderPath? {
    isRoot ? nil : OPMLFolderPath(Array(components.dropLast()))
  }

  public func appending(_ name: String) -> OPMLFolderPath {
    OPMLFolderPath(components + [name])
  }

  /// Every non-root ancestor path, outermost first, ending with `self`.
  public var prefixes: [OPMLFolderPath] {
    guard !isRoot else { return [] }
    return (1...components.count).map { OPMLFolderPath(Array(components.prefix($0))) }
  }

  public var description: String { components.joined(separator: " / ") }
}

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
public struct OPMLLibrarySnapshot: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public var feed: OPMLFeed
    /// Folders containing this feed (many-to-many). Empty = not filed.
    public var folders: [OPMLFolderPath]

    public init(feed: OPMLFeed, folders: [OPMLFolderPath] = []) {
      self.feed = feed
      self.folders = folders
    }
  }

  /// Subscriptions in store order.
  public var feeds: [Entry]
  /// Folders in store (sort) order, including empty ones. Parents should precede children.
  public var folders: [OPMLFolderPath]

  public init(feeds: [Entry] = [], folders: [OPMLFolderPath] = []) {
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
/// Foundation-only so it builds everywhere (including Linux CI). **No SyncStore conformer exists
/// yet**: the SwiftData-backed adapter (and how nested OPML folders map onto SyncStore's flat
/// folders) is pending follow-up work. Tests use ``InMemoryOPMLLibraryStore``. Requirements are
/// `async` so a future `@MainActor` (ModelContext-backed) adapter can satisfy them.
///
/// Implementations don't need to normalize or dedupe folder names: OPMLService resolves paths
/// against ``librarySnapshot()`` first and always ensures parents before children.
public protocol OPMLLibraryStore: Sendable {
  /// Current subscriptions, folders, and memberships.
  func librarySnapshot() async throws -> OPMLLibrarySnapshot

  /// Inserts `feed` keyed by `feed.normalizedURL`. Must never overwrite an existing feed
  /// (local edits win over imported data), which is what makes re-import idempotent.
  func insertFeedIfAbsent(_ feed: OPMLFeed) async throws -> OPMLInsertResult

  /// Creates the folder at `path` if missing. Called with the parent already ensured.
  /// Returns `true` if a folder was created.
  @discardableResult
  func ensureFolder(_ path: OPMLFolderPath) async throws -> Bool

  /// Adds `normalizedURL` to the folder at `path` (no-op if already a member).
  /// Returns `true` if a new membership was created.
  @discardableResult
  func linkFeed(normalizedURL: String, toFolder path: OPMLFolderPath) async throws -> Bool
}
