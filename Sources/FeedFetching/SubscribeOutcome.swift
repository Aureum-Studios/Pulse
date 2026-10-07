import Foundation

/// Result of attempting to subscribe to a pasted URL.
public enum SubscribeOutcome: Sendable, Equatable {
  /// The URL resolved to a single normalized feed (direct feed URL or single HTML alternate).
  case resolved(NormalizedFeed)
  /// HTML page exposed multiple feed alternates; caller must choose one.
  /// Always non-empty.
  case choose([FeedCandidate])
}
