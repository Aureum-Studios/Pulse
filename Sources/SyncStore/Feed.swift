import Foundation
import SwiftData

@Model
public final class Feed {
  /// Stable identity = normalized feed URL string.
  @Attribute(.unique) public var normalizedURL: String
  public var title: String?
  public var customTitle: String?
  public var siteURL: String?
  public var iconURL: String?
  public var formatRaw: String
  public var etag: String?
  public var lastModified: String?
  public var lastSuccessfulFetch: Date?
  public var healthRaw: String
  /// Per-feed mark-all-read watermark: items dated at or before this are read
  /// unless an explicit later `ItemState` says otherwise. See ``ReadState``.
  public var markAllReadBefore: Date?

  @Relationship(inverse: \Folder.feeds)
  public var folders: [Folder]

  @Relationship(deleteRule: .cascade, inverse: \Item.feed)
  public var items: [Item]

  public var format: StoredFeedFormat {
    get { StoredFeedFormat(rawValue: formatRaw) ?? .rss }
    set { formatRaw = newValue.rawValue }
  }

  public var health: FeedHealthState {
    get { FeedHealthState(rawValue: healthRaw) ?? .healthy }
    set { healthRaw = newValue.rawValue }
  }

  public init(
    normalizedURL: String,
    title: String? = nil,
    customTitle: String? = nil,
    siteURL: String? = nil,
    iconURL: String? = nil,
    format: StoredFeedFormat = .rss,
    etag: String? = nil,
    lastModified: String? = nil,
    lastSuccessfulFetch: Date? = nil,
    health: FeedHealthState = .healthy,
    markAllReadBefore: Date? = nil
  ) {
    self.normalizedURL = normalizedURL
    self.title = title
    self.customTitle = customTitle
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.formatRaw = format.rawValue
    self.etag = etag
    self.lastModified = lastModified
    self.lastSuccessfulFetch = lastSuccessfulFetch
    self.healthRaw = health.rawValue
    self.markAllReadBefore = markAllReadBefore
    self.folders = []
    self.items = []
  }
}
