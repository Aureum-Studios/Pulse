import Foundation
import SwiftData

/// The current local values of everything that syncs, read from SwiftData models.
///
/// This is the only place that decides which model fields are sync data: HTTP validators, fetch
/// health and item content are simply never read here.
struct LocalLibrarySnapshot: Sendable {
  struct MembershipPair: Hashable, Sendable {
    let folderID: String
    let feedURL: String

    var id: String { MembershipRecord.id(folderID: folderID, feedURL: feedURL) }
  }

  var settings: SettingsRecord.Values?
  var feeds: [String: FeedRecord.Values] = [:]
  var folders: [String: FolderRecord.Values] = [:]
  var memberships: Set<MembershipPair> = []
  var itemStates: [String: ItemStateRecord.Values] = [:]

  @MainActor
  static func read(from context: ModelContext) throws -> LocalLibrarySnapshot {
    var snapshot = LocalLibrarySnapshot()

    let singletonID = Settings.singletonID
    var settingsDescriptor = FetchDescriptor<Settings>(predicate: #Predicate { $0.id == singletonID })
    settingsDescriptor.fetchLimit = 1
    if let settings = try context.fetch(settingsDescriptor).first {
      snapshot.settings = SettingsRecord.Values(
        refreshIntervalSeconds: settings.refreshIntervalSeconds,
        textSize: settings.textSize,
        showUnreadBadge: settings.showUnreadBadge,
        todaySectioningMode: settings.todaySectioningMode,
        globalMarkAllReadBefore: settings.globalMarkAllReadBefore
      )
    }

    for feed in try context.fetch(FetchDescriptor<Feed>()) {
      snapshot.feeds[feed.normalizedURL] = FeedRecord.Values(
        title: feed.title,
        customTitle: feed.customTitle,
        siteURL: feed.siteURL,
        iconURL: feed.iconURL,
        format: feed.format,
        markAllReadBefore: feed.markAllReadBefore
      )
    }

    for folder in try context.fetch(FetchDescriptor<Folder>()) {
      snapshot.folders[folder.id] = FolderRecord.Values(name: folder.name, sortOrder: folder.sortOrder)
      for feed in folder.feeds {
        snapshot.memberships.insert(MembershipPair(folderID: folder.id, feedURL: feed.normalizedURL))
      }
    }

    for state in try context.fetch(FetchDescriptor<ItemState>()) {
      let isKept = state.isStarred || state.isSavedForLater
      snapshot.itemStates[state.itemID] = ItemStateRecord.Values(
        isRead: .init(state.isRead, changedAt: state.readChangedAt),
        isStarred: .init(state.isStarred, changedAt: state.starredChangedAt),
        isSavedForLater: .init(state.isSavedForLater, changedAt: state.savedForLaterChangedAt),
        isHidden: .init(state.isHidden, changedAt: state.hiddenChangedAt),
        reference: isKept ? try reference(forItemID: state.itemID, in: context) : nil
      )
    }

    return snapshot
  }

  @MainActor
  private static func reference(forItemID itemID: String, in context: ModelContext) throws -> ItemReference? {
    var descriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.id == itemID })
    descriptor.fetchLimit = 1
    // A reference must name its feed; an item detached by an unsubscribe has nothing to offer.
    guard let item = try context.fetch(descriptor).first, let feed = item.feed else { return nil }
    return ItemReference(
      feedURL: feed.normalizedURL,
      title: item.title,
      link: item.link,
      published: item.published,
      updatedAt: item.updatedAt,
      summary: item.summary
    )
  }
}
