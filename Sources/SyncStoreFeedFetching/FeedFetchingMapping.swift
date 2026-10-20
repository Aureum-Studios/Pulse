import FeedFetching
import SyncStore

// The one FeedFetching → SyncStore mapping (AUR-70). SyncStore does not depend on FeedFetching,
// so it lives in this adapter, like SyncStoreOPML. Used by FeedRefreshPipeline and first-run
// subscribe.

extension StoredFeedFormat {
  /// Exhaustive: a new `FeedFormat` case fails to compile here instead of silently storing `.rss`.
  public init(_ format: FeedFormat) {
    switch format {
    case .rss: self = .rss
    case .atom: self = .atom
    case .json: self = .json
    }
  }
}

extension SubscribedFeed {
  /// Identity and metadata of a freshly fetched feed. Items are dropped; refresh fetches them.
  public init(_ feed: NormalizedFeed) {
    self.init(
      normalizedURL: feed.id,
      title: feed.title,
      siteURL: feed.siteURL?.absoluteString,
      iconURL: feed.iconURL?.absoluteString,
      format: StoredFeedFormat(feed.format))
  }
}
