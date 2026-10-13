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
  /// Per-feed mark-all-read watermark. Per-device entries merged as a CRDT, read as the max of plausible entries (see ``MaxRegister``); never one LWW value. Absent in
  /// records written before AUR-68; those decode as `.empty`.
  public private(set) var markAllReadBefore: MaxRegister

  /// Plain synced values of a local `Feed` (subscription state is tracked separately).
  public struct Values: Equatable, Sendable {
    public var title: String?
    public var customTitle: String?
    public var siteURL: String?
    public var iconURL: String?
    public var format: StoredFeedFormat
    /// The **local** model's watermark (capture input). Record `values` leave it `nil`: read a
    /// record's watermark with `effectiveValue(ceiling:)`, never unfiltered.
    public var markAllReadBefore: Date?

    public init(
      title: String? = nil,
      customTitle: String? = nil,
      siteURL: String? = nil,
      iconURL: String? = nil,
      format: StoredFeedFormat = .rss,
      markAllReadBefore: Date? = nil
    ) {
      self.title = title
      self.customTitle = customTitle
      self.siteURL = siteURL
      self.iconURL = iconURL
      self.format = format
      self.markAllReadBefore = markAllReadBefore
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
      format: .baseline(defaults.format),
      markAllReadBefore: .empty
    )
  }

  init(
    feedURL: String,
    isSubscribed: LWWRegister<Bool>,
    title: LWWRegister<String?>,
    customTitle: LWWRegister<String?>,
    siteURL: LWWRegister<String?>,
    iconURL: LWWRegister<String?>,
    format: LWWRegister<StoredFeedFormat>,
    markAllReadBefore: MaxRegister
  ) {
    self.feedURL = feedURL
    self.isSubscribed = isSubscribed
    self.title = title
    self.customTitle = customTitle
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.format = format
    self.markAllReadBefore = markAllReadBefore
  }

  private enum CodingKeys: String, CodingKey {
    case feedURL, isSubscribed, title, customTitle, siteURL, iconURL, format, markAllReadBefore
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    feedURL = try container.value(.feedURL)
    isSubscribed = try container.value(.isSubscribed)
    title = try container.value(.title)
    customTitle = try container.value(.customTitle)
    siteURL = try container.value(.siteURL)
    iconURL = try container.value(.iconURL)
    format = try container.value(.format)
    // Records from before AUR-68 have no watermark.
    markAllReadBefore = try container.value(.markAllReadBefore, ifAbsent: MaxRegister.empty)
  }

  public var values: Values {
    Values(
      title: title.value,
      customTitle: customTitle.value,
      siteURL: siteURL.value,
      iconURL: iconURL.value,
      format: format.value,
      // Not the synced value: a reader needs `markAllReadBefore.effectiveValue(ceiling:)`.
      markAllReadBefore: nil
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
    result.markAllReadBefore = markAllReadBefore.merged(with: other.markAllReadBefore)
    return result
  }

  func writing(_ local: Values, using stamper: SyncStamper, watermarkCeiling: Date = .distantFuture) -> FeedRecord {
    var result = self
    result.title = title.writing(local.title, using: stamper)
    result.customTitle = customTitle.writing(local.customTitle, using: stamper)
    result.siteURL = siteURL.writing(local.siteURL, using: stamper)
    result.iconURL = iconURL.writing(local.iconURL, using: stamper)
    result.format = format.writing(local.format, using: stamper)
    result.markAllReadBefore = markAllReadBefore.writing(local.markAllReadBefore, using: stamper, ceiling: watermarkCeiling)
    return result
  }

  func writingSubscribed(_ subscribed: Bool, using stamper: SyncStamper) -> FeedRecord {
    var result = self
    result.isSubscribed = isSubscribed.writing(subscribed, using: stamper)
    return result
  }
}
