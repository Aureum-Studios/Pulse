import Foundation
import SwiftData
import SyncStore

/// Marks one feed read. The seam to AUR-55's `LibraryMutations.markAllRead(feedID:at:)`, the one
/// place the app marks all read (it also tells the Today widget). The app passes
/// `LibraryMutations` once it is on main; until then `InterimFeedMarkAllRead` stands in.
@MainActor
public protocol FeedMarkAllReading: AnyObject {
  func markAllRead(feedID: String, at date: Date) async throws
}

public enum FollowingActionError: Error, Equatable, Sendable {
  case feedNotFound(String)
}

/// Following's library edits (AUR-49): mark a feed read, unsubscribe from one or many, rename.
/// Each saves once (rolled back if the save fails, so a failure changes nothing) and then calls
/// `didChange` (the app nudges sync). Mark-all-read only goes through `markAllRead`.
@MainActor
public final class FollowingActions {
  private let context: ModelContext
  private let markAllReader: any FeedMarkAllReading
  private let didChange: @MainActor () -> Void
  private let now: () -> Date

  public init(
    context: ModelContext,
    markAllRead: any FeedMarkAllReading,
    now: @escaping () -> Date = { Date() },
    didChange: @escaping @MainActor () -> Void = {}
  ) {
    self.context = context
    self.markAllReader = markAllRead
    self.now = now
    self.didChange = didChange
  }

  /// Story 54: every item the feed has now reads as read (its watermark); a later explicit
  /// mark-unread still wins (`ReadState`).
  public func markAllRead(feedID: String) async throws {
    try await markAllReader.markAllRead(feedID: feedID, at: now())
    didChange()
  }

  /// Stories 22, 57: one save for the whole choice. Starred and Read Later items stay
  /// (`FeedUnsubscription`). Ids already gone are skipped.
  public func unsubscribe(feedIDs: Set<String>) throws {
    let ids = Array(feedIDs)
    let feeds = try context.fetch(FetchDescriptor<Feed>(predicate: #Predicate { ids.contains($0.normalizedURL) }))
    guard !feeds.isEmpty else { return }
    try save {
      for feed in feeds { try FeedUnsubscription.unsubscribe(feed, in: context) }
    }
  }

  /// Story 17: the user's name for the feed; blank goes back to the feed's own title.
  public func rename(feedID: String, to name: String) throws {
    let feed = try self.feed(feedID)
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let customTitle = trimmed.isEmpty ? nil : trimmed
    guard feed.customTitle != customTitle else { return }
    try save { feed.customTitle = customTitle }
  }

  private func feed(_ id: String) throws -> Feed {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == id })
    descriptor.fetchLimit = 1
    guard let feed = try context.fetch(descriptor).first else { throw FollowingActionError.feedNotFound(id) }
    return feed
  }

  private func save(_ change: () throws -> Void) throws {
    do {
      try change()
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    didChange()
  }
}

/// Stand-in for AUR-55's `LibraryMutations.markAllRead(feedID:at:)` until it is on main: the same
/// steps (advance the feed's watermark, save, roll back on failure) without its Today-widget
/// notification. Delete it, and pass `LibraryMutations`, when AUR-55 lands.
@MainActor
public final class InterimFeedMarkAllRead: FeedMarkAllReading {
  private let context: ModelContext

  public init(context: ModelContext) { self.context = context }

  public func markAllRead(feedID: String, at date: Date) async throws {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedID })
    descriptor.fetchLimit = 1
    guard let feed = try context.fetch(descriptor).first else { throw FollowingActionError.feedNotFound(feedID) }
    feed.advanceMarkAllRead(to: date)
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }
}
