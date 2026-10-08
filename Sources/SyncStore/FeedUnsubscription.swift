import Foundation
import SwiftData

/// Removing a subscription without losing what the user kept (story 64: saved items stay
/// available after unsubscribing from their feed).
public enum FeedUnsubscription {
  /// Deletes `feed` and its cached items, **except** items the user starred or saved for later.
  /// Those are detached (`feed = nil`) and keep their title, link, dates, summary and cached
  /// content, so Saved still lists them. `ItemState` rows are untouched; folder memberships go
  /// away with the feed (`.nullify`).
  ///
  /// Use this rather than `context.delete(feed)`, whose `Feed.items` cascade would delete kept
  /// items too. Sync applies remote unsubscribes through it. Does not save the context.
  public static func unsubscribe(_ feed: Feed, in context: ModelContext) throws {
    let keptItemIDs = try keptItemIDs(in: context)
    for item in feed.items where keptItemIDs.contains(item.id) {
      item.feed = nil
    }
    context.delete(feed)
  }

  private static func keptItemIDs(in context: ModelContext) throws -> Set<String> {
    let descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.isStarred || $0.isSavedForLater })
    return Set(try context.fetch(descriptor).map(\.itemID))
  }
}
