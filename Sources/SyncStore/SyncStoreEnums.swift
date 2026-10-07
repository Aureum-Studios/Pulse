import Foundation

/// Stored feed format — owned by SyncStore to avoid coupling to FeedFetching.
public enum StoredFeedFormat: String, Codable, Sendable, CaseIterable {
  case rss
  case atom
  case json
}

/// Whether full item content is retained locally or only reference metadata.
public enum ContentRetentionStatus: String, Codable, Sendable, CaseIterable {
  case full
  case referenceOnly
}

/// Coarse feed health for banners / backoff (detailed history lives in FeedHealth later).
public enum FeedHealthState: String, Codable, Sendable, CaseIterable {
  case healthy
  case degraded
  case failing
}

/// How Today sections are grouped.
public enum TodaySectioningMode: String, Codable, Sendable, CaseIterable {
  case time
  case folder
  case both
}
