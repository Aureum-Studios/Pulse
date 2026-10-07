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
  public var updated: Date?
  public var summary: String?
  public var contentHTML: String?
  public var imageURL: String?
  public var retentionRaw: String

  public var feed: Feed?

  public var retentionStatus: ContentRetentionStatus {
    get { ContentRetentionStatus(rawValue: retentionRaw) ?? .full }
    set { retentionRaw = newValue.rawValue }
  }

  public init(
    id: String,
    title: String? = nil,
    link: String? = nil,
    author: String? = nil,
    published: Date? = nil,
    updated: Date? = nil,
    summary: String? = nil,
    contentHTML: String? = nil,
    imageURL: String? = nil,
    retentionStatus: ContentRetentionStatus = .full,
    feed: Feed? = nil
  ) {
    self.id = id
    self.title = title
    self.link = link
    self.author = author
    self.published = published
    self.updated = updated
    self.summary = summary
    self.contentHTML = contentHTML
    self.imageURL = imageURL
    self.retentionRaw = retentionStatus.rawValue
    self.feed = feed
  }
}
