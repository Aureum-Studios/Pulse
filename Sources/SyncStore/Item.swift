import Foundation
import SwiftData

@Model
public final class Item {
  /// Stable identity: feed id + GUID/id → link → hash(title+date).
  @Attribute(.unique) public var id: String
  public var title: String?
  public var link: String?
  public var author: String?
  public var published: Date?
  /// Feed-provided "updated" date. Deliberately named `updatedAt` (no `updated` alias):
  /// a SwiftData attribute named `updated` collides with `NSManagedObject.isUpdated`
  /// (KVC key `updated`) and reads back as 2001-01-01 after save.
  public var updatedAt: Date?
  /// Local arrival time: when this device first stored the item. Set once on insert and never
  /// synced; it is device-local, not feed content.
  ///
  /// Mark-all-read coverage clamps to this date (see ``ReadState``), so every item present when
  /// a watermark is taken is covered, including undated items (RSS without `<pubDate>`) and
  /// items whose feed date is in the future.
  public var firstSeenAt: Date
  public var summary: String?
  /// Heavy cached content. Write via ``storeFullContent(html:imageURL:)`` (or `init`) so
  /// `retentionStatus` stays in sync; cleared by ``demoteToReferenceOnly()``.
  public private(set) var contentHTML: String?
  /// Heavy cached content (see ``contentHTML``).
  public private(set) var imageURL: String?
  public var retentionRaw: String

  public var feed: Feed?

  /// Unknown raw values (e.g. legacy `"legacy"`) read as `.full`.
  public var retentionStatus: ContentRetentionStatus {
    get { ContentRetentionStatus(rawValue: retentionRaw) ?? .full }
    set { retentionRaw = newValue.rawValue }
  }

  /// - Parameter firstSeenAt: Local arrival time. Defaults to `.now` (the insert time); inject a
  ///   fixed date in tests.
  public init(
    id: String,
    title: String? = nil,
    link: String? = nil,
    author: String? = nil,
    published: Date? = nil,
    updatedAt: Date? = nil,
    summary: String? = nil,
    contentHTML: String? = nil,
    imageURL: String? = nil,
    retentionStatus: ContentRetentionStatus = .full,
    firstSeenAt: Date = .now,
    feed: Feed? = nil
  ) {
    self.id = id
    self.title = title
    self.link = link
    self.author = author
    self.published = published
    self.updatedAt = updatedAt
    self.firstSeenAt = firstSeenAt
    self.summary = summary
    self.contentHTML = contentHTML
    self.imageURL = imageURL
    self.retentionRaw = retentionStatus.rawValue
    self.feed = feed
  }
}

extension Item {
  /// Store (or re-store) full content and mark the item `.full`.
  public func storeFullContent(html: String?, imageURL: String?) {
    contentHTML = html
    self.imageURL = imageURL
    retentionStatus = .full
  }

  /// Drop heavy content, bound `summary` to ``ContentRetention/referenceSummaryMaxLength``
  /// characters, and mark reference-only. Keeps id, title, link, author, published,
  /// updatedAt, the (bounded) summary, and feed. Idempotent.
  public func demoteToReferenceOnly() {
    contentHTML = nil
    imageURL = nil
    if let summary, summary.count > ContentRetention.referenceSummaryMaxLength {
      self.summary = String(summary.prefix(ContentRetention.referenceSummaryMaxLength))
    }
    retentionStatus = .referenceOnly
  }

  /// True when `contentHTML` or `imageURL` is still present, regardless of `retentionRaw`.
  var hasHeavyContent: Bool {
    contentHTML != nil || imageURL != nil
  }

  /// UTF-8 bytes of `summary` beyond its bounded (truncated) form; 0 when within bound.
  var summaryOverflowBytes: Int {
    guard let summary, summary.count > ContentRetention.referenceSummaryMaxLength else { return 0 }
    let bounded = summary.prefix(ContentRetention.referenceSummaryMaxLength)
    return summary.utf8.count - bounded.utf8.count
  }

  /// Bytes a demotion would reclaim: `contentHTML` + `imageURL` UTF-8 + summary overflow.
  var reclaimableBytes: Int {
    (contentHTML?.utf8.count ?? 0) + (imageURL?.utf8.count ?? 0) + summaryOverflowBytes
  }

  /// Whether demotion would change anything: heavy content present, status not
  /// `.referenceOnly` (including unknown raw values), or summary over the bound.
  var needsDemotion: Bool {
    hasHeavyContent
      || retentionRaw != ContentRetentionStatus.referenceOnly.rawValue
      || summaryOverflowBytes > 0
  }
}
