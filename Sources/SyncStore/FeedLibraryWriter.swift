import Foundation
import SwiftData

/// A fetched feed in SyncStore's own terms (no FeedFetching types), as written by refresh.
public struct FeedRefreshContent: Sendable, Equatable {
  public struct Entry: Sendable, Equatable {
    public var id: String
    public var title: String?
    public var link: String?
    public var author: String?
    public var published: Date?
    public var updatedAt: Date?
    public var summary: String?
    public var contentHTML: String?
    public var imageURL: String?

    public init(
      id: String, title: String? = nil, link: String? = nil, author: String? = nil,
      published: Date? = nil, updatedAt: Date? = nil, summary: String? = nil,
      contentHTML: String? = nil, imageURL: String? = nil
    ) {
      self.id = id
      self.title = title
      self.link = link
      self.author = author
      self.published = published
      self.updatedAt = updatedAt
      self.summary = summary
      self.contentHTML = contentHTML
      self.imageURL = imageURL
    }
  }

  public var title: String?
  public var siteURL: String?
  public var iconURL: String?
  public var format: StoredFeedFormat?
  public var entries: [Entry]

  public init(
    title: String? = nil, siteURL: String? = nil, iconURL: String? = nil,
    format: StoredFeedFormat? = nil, entries: [Entry] = []
  ) {
    self.title = title
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.format = format
    self.entries = entries
  }
}

/// HTTP cache validators as stored on `Feed`.
public struct StoredValidators: Sendable, Equatable {
  public var etag: String?
  public var lastModified: String?
  public init(etag: String? = nil, lastModified: String? = nil) {
    self.etag = etag
    self.lastModified = lastModified
  }
}

/// What refresh needs from the library. `FeedLibraryWriter` is the SwiftData implementation.
public protocol FeedLibraryWriting: Sendable {
  /// Normalized URLs (feed identities) of every subscribed feed.
  func subscribedFeedIDs() async throws -> [String]
  func validators(for feedID: String) async throws -> StoredValidators
  /// 304: only validators and `lastSuccessfulFetch` change.
  func applyNotModified(feedID: String, validators: StoredValidators, at now: Date) async throws
  /// 200: feed metadata + item upsert. A feed unsubscribed meanwhile is left alone.
  func apply(_ content: FeedRefreshContent, feedID: String, validators: StoredValidators, at now: Date) async throws
}

/// Background SwiftData writer for refresh results (AUR-37). Lives in SyncStore so schema and
/// retention rules stay in one target.
@ModelActor
public actor FeedLibraryWriter: FeedLibraryWriting {
  public func subscribedFeedIDs() throws -> [String] {
    try modelContext.fetch(FetchDescriptor<Feed>()).map(\.normalizedURL)
  }

  public func validators(for feedID: String) throws -> StoredValidators {
    guard let feed = try row(feedID) else { return StoredValidators() }
    return StoredValidators(etag: feed.etag, lastModified: feed.lastModified)
  }

  public func applyNotModified(feedID: String, validators: StoredValidators, at now: Date) throws {
    guard let feed = try row(feedID) else { return }
    feed.etag = validators.etag
    feed.lastModified = validators.lastModified
    feed.lastSuccessfulFetch = now
    try modelContext.save()
  }

  public func apply(
    _ content: FeedRefreshContent, feedID: String, validators: StoredValidators, at now: Date
  ) throws {
    guard let feed = try row(feedID) else { return }  // unsubscribed while fetching
    feed.etag = validators.etag
    feed.lastModified = validators.lastModified
    feed.lastSuccessfulFetch = now
    if let title = content.title { feed.title = title }
    if let site = content.siteURL { feed.siteURL = site }
    if let icon = content.iconURL { feed.iconURL = icon }
    if let format = content.format { feed.format = format }

    let ids = content.entries.map(\.id)
    let existing = try modelContext.fetch(FetchDescriptor<Item>(predicate: #Predicate { ids.contains($0.id) }))
    let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for entry in content.entries {
      if let item = byID[entry.id] {
        item.title = entry.title
        item.link = entry.link
        item.author = entry.author
        item.published = entry.published
        item.updatedAt = entry.updatedAt
        // A demoted (reference-only) item keeps its bounded form; retention owns that.
        if item.retentionStatus == .full {
          item.summary = entry.summary
          item.storeFullContent(html: entry.contentHTML, imageURL: entry.imageURL)
        }
      } else {
        modelContext.insert(Item(
          id: entry.id, title: entry.title, link: entry.link, author: entry.author,
          published: entry.published, updatedAt: entry.updatedAt, summary: entry.summary,
          contentHTML: entry.contentHTML, imageURL: entry.imageURL,
          firstSeenAt: now, feed: feed))
      }
    }
    try modelContext.save()
  }

  private func row(_ feedID: String) throws -> Feed? {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedID })
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }
}
