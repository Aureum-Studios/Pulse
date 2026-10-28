#if DEBUG
import Foundation
import SwiftData
import SyncStore

/// UI-test articles (AUR-52, Debug only): `-PulseUITestArticles` replaces the library with a known
/// set before the session starts, so the list and Settings journeys see the same rows every run.
/// Ids and titles mirror `ListActionsJourneyTests`. The badge starts off so no permission prompt
/// appears unless a test turns it on.
enum UITestArticles {
  static let argument = "-PulseUITestArticles"
  static let feedURL = "https://seed.invalid/feed"

  /// (id, title, minutes ago, read, starred, saved)
  static let articles: [(String, String, Double, Bool, Bool, Bool)] = [
    ("seed-1", "Saved Unread One", 1, false, false, true),
    ("seed-2", "Saved Read Two", 2, true, false, true),
    ("seed-3", "Saved Unread Three", 3, false, false, true),
    ("seed-4", "Starred Unread Four", 4, false, true, false),
    // Not starred or saved, so Clear Cached Content has something to remove.
    ("seed-5", "Plain Five", 5, false, false, false),
  ]

  @MainActor static func seedIfRequested(_ context: ModelContext) throws {
    guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
    try context.delete(model: ItemState.self)
    try context.delete(model: Item.self)
    try context.delete(model: Feed.self)
    try context.delete(model: Folder.self)
    let settings = try SyncStoreSchema.settings(in: context)
    settings.textSize = Settings.defaultTextSize
    settings.showUnreadBadge = false
    let feed = Feed(normalizedURL: feedURL, title: "Seed Feed")
    context.insert(feed)
    let now = Date()
    for (id, title, minutesAgo, read, starred, saved) in articles {
      let published = now.addingTimeInterval(-minutesAgo * 60)
      context.insert(
        Item(id: id, title: title, published: published,
             contentHTML: String(repeating: "Lorem ipsum ", count: 2000), firstSeenAt: published, feed: feed))
      let state = ItemState(itemID: id)
      state.markRead(read, at: now)
      state.markStarred(starred, at: now)
      state.markSavedForLater(saved, at: now)
      context.insert(state)
    }
    try context.save()
  }
}
#endif
