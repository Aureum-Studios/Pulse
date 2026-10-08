import Foundation

/// Subscription data for one feed, keyed by its normalized feed URL.
///
/// Because the key *is* the normalized URL, two devices that subscribe to the same feed produce
/// the same key and their records merge into one subscription.
///
/// Only what describes the subscription syncs. HTTP validators (ETag / Last-Modified), the last
/// successful fetch and health are per-device fetch state and are not part of this record.
///
/// `isSubscribed == false` is the **unsubscribe tombstone**. It is an LWW field like any other, so
/// it beats every older write, and only a newer explicit subscribe brings the feed back. Edits to
/// other fields (e.g. a rename on a stale device) are still merged but never resurrect the feed.
public struct FeedRecord: Codable, Sendable, Equatable {
  public let feedURL: String
  public private(set) var isSubscribed: LWWRegister<Bool>
  public private(set) var title: LWWRegister<String?>
  public private(set) var customTitle: LWWRegister<String?>
  public private(set) var siteURL: LWWRegister<String?>
  public private(set) var iconURL: LWWRegister<String?>
  public private(set) var format: LWWRegister<StoredFeedFormat>

  /// Plain synced values of a local `Feed` (subscription state is tracked separately).
  public struct Values: Equatable, Sendable {
    public var title: String?
    public var customTitle: String?
    public var siteURL: String?
    public var iconURL: String?
    public var format: StoredFeedFormat

    public init(
      title: String? = nil,
      customTitle: String? = nil,
      siteURL: String? = nil,
      iconURL: String? = nil,
      format: StoredFeedFormat = .rss
    ) {
      self.title = title
      self.customTitle = customTitle
      self.siteURL = siteURL
      self.iconURL = iconURL
      self.format = format
    }
  }

  /// A record nobody has written: not subscribed, every field at its default with a baseline stamp.
  public static func baseline(feedURL: String) -> FeedRecord {
    let defaults = Values()
    return FeedRecord(
      feedURL: feedURL,
      isSubscribed: .baseline(false),
      title: .baseline(defaults.title),
      customTitle: .baseline(defaults.customTitle),
      siteURL: .baseline(defaults.siteURL),
      iconURL: .baseline(defaults.iconURL),
      format: .baseline(defaults.format)
    )
  }

  public var values: Values {
    Values(
      title: title.value,
      customTitle: customTitle.value,
      siteURL: siteURL.value,
      iconURL: iconURL.value,
      format: format.value
    )
  }

  func merged(with other: FeedRecord) -> FeedRecord {
    var result = self
    result.isSubscribed = isSubscribed.merged(with: other.isSubscribed)
    result.title = title.merged(with: other.title)
    result.customTitle = customTitle.merged(with: other.customTitle)
    result.siteURL = siteURL.merged(with: other.siteURL)
    result.iconURL = iconURL.merged(with: other.iconURL)
    result.format = format.merged(with: other.format)
    return result
  }

  func writing(_ local: Values, using stamper: SyncStamper) -> FeedRecord {
    var result = self
    result.title = title.writing(local.title, using: stamper)
    result.customTitle = customTitle.writing(local.customTitle, using: stamper)
    result.siteURL = siteURL.writing(local.siteURL, using: stamper)
    result.iconURL = iconURL.writing(local.iconURL, using: stamper)
    result.format = format.writing(local.format, using: stamper)
    return result
  }

  func writingSubscribed(_ subscribed: Bool, using stamper: SyncStamper) -> FeedRecord {
    var result = self
    result.isSubscribed = isSubscribed.writing(subscribed, using: stamper)
    return result
  }
}
