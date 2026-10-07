import Foundation

/// Subscribe-scoped errors for paste-URL flow (Stories 12–16).
/// Transport-level typed errors (dns/tls/timeout/httpStatus) are owned by AUR-19.
public enum SubscribeError: Error, Sendable, Equatable {
  /// `existingNormalizedFeedIDs` already contains this normalized feed URL.
  case duplicate(normalizedFeedURL: String)
  /// Body is neither a parseable feed nor HTML with feed alternates.
  case notAFeed
  /// URL could not be normalized / used as a feed address.
  case invalidURL
  /// Transport failed while fetching.
  case fetchFailed(String?)
  /// Bytes were fetched but could not be parsed as a feed.
  case parseFailed(String?)
}
