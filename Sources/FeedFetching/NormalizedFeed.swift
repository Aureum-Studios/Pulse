import Foundation

public enum FeedFormat: String, Sendable, Equatable {
  case rss
  case atom
  case json
}

public struct NormalizedFeed: Sendable, Equatable {
  /// Stable feed identity = normalized feed URL string (from sourceFeedURL).
  public let id: String
  public let format: FeedFormat
  public let title: String?
  public let siteURL: URL?
  public let iconURL: URL?
  public let items: [NormalizedItem]

  public init(
    id: String,
    format: FeedFormat,
    title: String?,
    siteURL: URL?,
    iconURL: URL?,
    items: [NormalizedItem]
  ) {
    self.id = id
    self.format = format
    self.title = title
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.items = items
  }
}

public struct NormalizedItem: Sendable, Equatable {
  /// Stable: "\(feedID)|\(localID)" where localID is guid/id → absolute link → hash(title+date)
  public let id: String
  public let title: String?
  public let link: URL?
  public let author: String?
  public let published: Date?
  public let updated: Date?
  public let summary: String?
  public let contentHTML: String?
  public let imageURL: URL?

  public init(
    id: String,
    title: String?,
    link: URL?,
    author: String?,
    published: Date?,
    updated: Date?,
    summary: String?,
    contentHTML: String?,
    imageURL: URL?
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
  }
}
