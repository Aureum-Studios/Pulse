import Foundation
import SwiftData

/// A feed being added to the library: identity plus the metadata known at subscribe time.
/// Items are not part of it; they arrive with the next refresh.
public struct SubscribedFeed: Sendable, Equatable {
  public var normalizedURL: String
  public var title: String?
  public var customTitle: String?
  public var siteURL: String?
  public var iconURL: String?
  /// `nil` keeps the `Feed` default; refresh corrects it on the first fetch.
  public var format: StoredFeedFormat?

  public init(
    normalizedURL: String,
    title: String? = nil,
    customTitle: String? = nil,
    siteURL: String? = nil,
    iconURL: String? = nil,
    format: StoredFeedFormat? = nil
  ) {
    self.normalizedURL = normalizedURL
    self.title = title
    self.customTitle = customTitle
    self.siteURL = siteURL
    self.iconURL = iconURL
    self.format = format
  }
}

/// Adding subscriptions to the library (AUR-70). One place for the identity check, the insert and
/// the save/rollback, shared by subscribe (first run) and OPML import. Nonisolated; call on the
/// context's own actor.
public enum FeedSubscriptions {
  /// Normalized URLs (feed identities) of every subscribed feed, for FeedFetching's duplicate check.
  public static func subscribedFeedIDs(in context: ModelContext) throws -> Set<String> {
    var descriptor = FetchDescriptor<Feed>()
    descriptor.propertiesToFetch = [\.normalizedURL]
    return Set(try context.fetch(descriptor).map(\.normalizedURL))
  }

  /// Whether a feed with this identity is in the library (one predicate lookup).
  public static func isSubscribed(_ normalizedURL: String, in context: ModelContext) throws -> Bool {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == normalizedURL })
    descriptor.fetchLimit = 1
    return try context.fetchCount(descriptor) > 0
  }

  /// Inserts and saves a `Feed` unless one with the same identity exists (checked at write time,
  /// so a feed that arrived meanwhile, e.g. via sync, is not duplicated). Rolls back on a failed
  /// save. Returns whether a row was written.
  @discardableResult
  public static func insertFeedIfAbsent(_ feed: SubscribedFeed, in context: ModelContext) throws -> Bool {
    guard try !isSubscribed(feed.normalizedURL, in: context) else { return false }
    let row = Feed(
      normalizedURL: feed.normalizedURL,
      title: feed.title,
      customTitle: feed.customTitle,
      siteURL: feed.siteURL,
      iconURL: feed.iconURL)
    if let format = feed.format { row.format = format }
    context.insert(row)
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    return true
  }
}
