import Foundation

/// What an import did, for the post-import summary (added / skipped / failed).
public struct OPMLImportSummary: Equatable, Sendable {
  public enum SkipReason: Equatable, Sendable {
    /// The library already had this feed before the import.
    case alreadySubscribed
    /// The same feed appeared earlier in this file (e.g. listed in several folders).
    /// Its folder memberships are still applied.
    case duplicateInFile
    /// A non-feed outline such as `type="link"` or `type="include"`.
    case notAFeed
  }

  public enum FailureReason: Error, Equatable, Sendable {
    /// A feed outline with an empty URL attribute.
    case missingURL
    /// Couldn't be turned into an absolute http(s) URL (garbage, or relative with no base).
    case invalidURL
    /// Parsed, but the scheme isn't http/https/feed (e.g. `mailto:`, `javascript:`).
    case unsupportedScheme(String)
    /// The store threw while inserting the feed.
    case storeError(String)
  }

  public struct Skipped: Equatable, Sendable {
    public var normalizedURL: String?
    public var name: String?
    public var reason: SkipReason
  }

  public struct Failure: Equatable, Sendable {
    /// The URL attribute as found in the file (before cleanup).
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
  /// Non-fatal store errors while linking folders (the feed itself was handled).
  public var warnings: [String] = []
  /// The file had broken XML; entries up to the break were imported.
  public var recoveredFromMalformedXML: Bool = false

  public var added: Int { addedFeeds.count }
  public var skipped: Int { skippedEntries.count }
  public var failed: Int { failures.count }

  /// Feed entries seen in the file: `added + skipped + failed`.
  public var total: Int { added + skipped + failed }

  public init() {}
}
