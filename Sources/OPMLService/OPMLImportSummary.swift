import Foundation

/// A store call that threw during import. Typed so UI can localize by case; the underlying error's
/// text is kept only for logs/diagnostics.
public struct OPMLStoreError: Error, Equatable, Sendable {
  public enum Operation: Equatable, Sendable {
    case insertFeed
    case ensureFolder
    case linkFeed
  }

  public let operation: Operation
  /// Fully qualified type of the thrown error, e.g. `"SyncStore.SomeError"`.
  public let underlyingType: String
  /// `String(describing:)` of the thrown error. Diagnostics only; not user-facing copy.
  public let underlyingDescription: String

  public init(operation: Operation, underlyingType: String, underlyingDescription: String) {
    self.operation = operation
    self.underlyingType = underlyingType
    self.underlyingDescription = underlyingDescription
  }

  init(operation: Operation, underlying error: any Error) {
    self.init(
      operation: operation,
      underlyingType: String(reflecting: type(of: error)),
      underlyingDescription: String(describing: error)
    )
  }
}

/// What an import did, for the post-import summary (added / skipped / failed).
public struct OPMLImportSummary: Equatable, Sendable {
  public enum SkipReason: Equatable, Sendable {
    /// The library already had this feed before the import.
    case alreadySubscribed
    /// The same feed appeared earlier in this file (e.g. listed in several folders).
    /// Its folder memberships are still applied.
    case duplicateInFile
    /// A non-feed outline such as `type="link"` or `type="include"` (includes aren't fetched).
    case notAFeed
  }

  public enum FailureReason: Error, Equatable, Sendable {
    /// A feed outline with no usable URL attribute (empty `xmlUrl`, or a feed `type` /
    /// `htmlUrl` with no `xmlUrl`/`url` at all).
    case missingURL
    /// Couldn't be turned into an absolute http(s) URL (garbage, or relative with no base).
    case invalidURL
    /// Parsed, but the scheme isn't http/https/feed (e.g. `mailto:`, `javascript:`).
    case unsupportedScheme(String)
    /// The store threw while inserting the feed.
    case store(OPMLStoreError)
  }

  /// Non-fatal problems: the feed entry itself was counted (added/skipped), but something around
  /// it didn't apply.
  public enum Warning: Equatable, Sendable {
    /// Creating `folder` failed; feeds under it were left unfiled.
    case folderNotCreated(folder: OPMLFolderPath, error: OPMLStoreError)
    /// Adding feed `normalizedURL` to `folder` failed.
    case folderLinkFailed(normalizedURL: String, folder: OPMLFolderPath, error: OPMLStoreError)
    /// Folders nested deeper than `maxDepth` were flattened into `folder` (the deepest kept level).
    case folderNestingTooDeep(folder: OPMLFolderPath, maxDepth: Int)
  }

  public struct Skipped: Equatable, Sendable {
    public var normalizedURL: String?
    public var name: String?
    public var reason: SkipReason
  }

  public struct Failure: Equatable, Sendable {
    /// The URL attribute as found in the file (before cleanup); `nil` if there was none.
    public var rawURL: String?
    public var name: String?
    public var folder: OPMLFolderPath
    public var reason: FailureReason
  }

  /// Normalized URLs of newly subscribed feeds, in file order.
  public var addedFeeds: [String] = []
  public var skippedEntries: [Skipped] = []
  public var failures: [Failure] = []
  /// Folders that didn't exist before the import.
  public var foldersCreated: Int = 0
  /// Feed↔folder links that didn't exist before (includes links for already-subscribed feeds).
  public var membershipsCreated: Int = 0
  public var warnings: [Warning] = []
  /// The file had a fatal XML error; only entries before the error were imported.
  public var recoveredFromMalformedXML: Bool = false

  public var added: Int { addedFeeds.count }
  public var skipped: Int { skippedEntries.count }
  public var failed: Int { failures.count }

  /// Feed entries seen in the file: `added + skipped + failed`.
  public var total: Int { added + skipped + failed }

  public init() {}
}
