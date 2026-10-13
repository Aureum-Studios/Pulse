import Foundation
import SwiftData

/// Projects merged records onto the local SwiftData models (the inverse of
/// ``LocalLibrarySnapshot``). Never touches fetch-only fields (validators, health) or item content.
/// Does not save the context; the engine owns transaction boundaries.
@MainActor
struct LocalModelApplier {
  let context: ModelContext
  /// Applies `records` (merged versions that differ from what this device had).
  ///
  /// `membershipShadows` is every membership this device knows after merging: when a feed or
  /// folder appears locally, its memberships are restored from it even if they weren't in this batch.
  ///
  /// `folderForwards` maps merged-away folder ids to the folder they were merged into (AUR-67,
  /// from ``FolderRecord/mergedInto``); late memberships and renames aimed at them are redirected.
  func apply(
    _ records: [SyncRecord], membershipShadows: [MembershipRecord], folderForwards: [String: String] = [:]
  ) throws {
    var createdFeedURLs: Set<String> = []
    var createdFolderIDs: Set<String> = []
    var memberships: [MembershipRecord] = []
    var itemStates: [ItemStateRecord] = []
    var mergedAway: [FolderRecord] = []

    for record in records {
      switch record {
      case .settings(let settings):
        try apply(settings)
      case .feed(let feed):
        if try apply(feed) { createdFeedURLs.insert(feed.feedURL) }
      case .folder(let folder) where folder.isDeleted.value && folder.mergedInto.value != nil:
        mergedAway.append(folder)  // after every other folder, so its survivor exists
      case .folder(let folder):
        if try apply(folder) { createdFolderIDs.insert(folder.folderID) }
      case .membership(let membership):
        memberships.append(membership)
      case .itemState(let state):
        itemStates.append(state)
      }
    }

    for folder in mergedAway {
      try applyMergedAway(folder, forwards: folderForwards)
    }

    let restored = membershipShadows.filter {
      createdFeedURLs.contains($0.feedURL) || createdFolderIDs.contains($0.folderID)
    }
    for membership in memberships + restored {
      try apply(membership, forwards: folderForwards)
    }
    for state in itemStates {
      try apply(state)
    }
  }

  // MARK: - Per kind

  private func apply(_ record: SettingsRecord) throws {
    let settings = try SyncStoreSchema.settings(in: context)
    let values = record.values
    settings.refreshIntervalSeconds = values.refreshIntervalSeconds
    settings.textSize = values.textSize
    settings.showUnreadBadge = values.showUnreadBadge
    settings.todaySectioningMode = values.todaySectioningMode
    // Watermarks are applied by `reconcileWatermarks(from:ceiling:)`, which needs the reader's ceiling.
  }

  /// Returns true when the feed was created locally.
  private func apply(_ record: FeedRecord) throws -> Bool {
    let existing = try feed(record.feedURL)
    guard record.isSubscribed.value else {
      if let existing { try FeedUnsubscription.unsubscribe(existing, in: context) }
      return false
    }
    let feed = existing ?? Feed(normalizedURL: record.feedURL)
    let values = record.values
    feed.title = values.title
    feed.customTitle = values.customTitle
    feed.siteURL = values.siteURL
    feed.iconURL = values.iconURL
    feed.format = values.format
    // Watermarks: see `reconcileWatermarks(from:ceiling:)`.
    guard existing == nil else { return false }
    context.insert(feed)
    return true
  }

  /// Returns true when the folder was created locally.
  private func apply(_ record: FolderRecord) throws -> Bool {
    let existing = try folder(record.folderID)
    guard !record.isDeleted.value else {
      // `.nullify` drops memberships only; the feeds stay subscribed.
      if let existing { context.delete(existing) }
      return false
    }
    let values = record.values
    if let existing {
      existing.name = values.name
      existing.sortOrder = values.sortOrder
      return false
    }
    context.insert(Folder(id: record.folderID, name: values.name, sortOrder: values.sortOrder))
    return true
  }

  /// AUR-67 forwarding tombstone: moves whatever the merged-away folder still holds locally (e.g. a
  /// feed filed into it here before this device saw the merge) into the survivor, then deletes it.
  /// A late rename is not applied here: the engine resolves it into the survivor's own record by
  /// stamp (``SyncShadowStore/forwardLateRenames(in:forwards:)``) and that record is applied.
  private func applyMergedAway(_ record: FolderRecord, forwards: [String: String]) throws {
    let survivor = try survivingFolder(for: record.folderID, forwards: forwards)
    if let existing = try folder(record.folderID) {
      if let survivor { FolderMergeStep.moveFeeds(from: existing, to: survivor) }
      context.delete(existing)
    }
  }

  private func apply(_ record: MembershipRecord, forwards: [String: String]) throws {
    guard let feed = try feed(record.feedURL) else { return }
    let folder: Folder
    if let local = try self.folder(record.folderID) {
      folder = local
    } else if record.isMember.value, let survivor = try survivingFolder(for: record.folderID, forwards: forwards) {
      // A feed filed into a merged-away folder by a device that hadn't seen the merge (AUR-67).
      folder = survivor
    } else {
      return
    }
    let isMember = folder.feeds.contains { $0.normalizedURL == record.feedURL }
    if record.isMember.value && !isMember {
      folder.feeds.append(feed)
    } else if !record.isMember.value && isMember {
      folder.feeds.removeAll { $0.normalizedURL == record.feedURL }
    }
  }

  private func apply(_ record: ItemStateRecord) throws {
    let itemID = record.itemID
    var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    descriptor.fetchLimit = 1
    let existing = try context.fetch(descriptor).first
    // Any explicit write counts, not just a set flag: an explicit unread (`isRead == false` with a
    // real stamp) carries the `readChangedAt` that beats an older mark-all-read watermark.
    let stamps = [record.isRead.stamp, record.isStarred.stamp, record.isSavedForLater.stamp, record.isHidden.stamp]
    let anyFieldWritten = stamps.contains { !$0.isBaseline }
    guard existing != nil || anyFieldWritten else { return }

    let state: ItemState
    if let existing {
      state = existing
    } else {
      state = ItemState(itemID: itemID)
      context.insert(state)
    }
    state.isRead = record.isRead.value
    state.readChangedAt = Self.changedAt(record.isRead.stamp)
    state.isStarred = record.isStarred.value
    state.starredChangedAt = Self.changedAt(record.isStarred.stamp)
    state.isSavedForLater = record.isSavedForLater.value
    state.savedForLaterChangedAt = Self.changedAt(record.isSavedForLater.stamp)
    state.isHidden = record.isHidden.value
    state.hiddenChangedAt = Self.changedAt(record.isHidden.stamp)
  }

  /// Story 64 invariant: every kept (starred/saved) item with a synced reference has a local
  /// `Item`. Recreates missing ones as reference-only so they can be listed and re-fetched: on a
  /// device that never fetched the item, or one whose copy was deleted along with its feed.
  /// Existing items are left alone. Idempotent.
  func restoreMissingKeptItems(from states: [ItemStateRecord]) throws {
    for state in states where state.isKept {
      guard let reference = state.reference.value else { continue }
      try insertReferenceItemIfMissing(itemID: state.itemID, reference: reference)
    }
  }

  /// Applies synced watermarks: every local watermark is lifted, in full, through `advance*`, to its
  /// record's effective value for this device (max of entries `<= ceiling`,
  /// `MaxRegister.ceiling(now:)`). Runs every round, so it also covers records that didn't change
  /// (e.g. a feed re-created by a re-subscribe) and fast entries that became plausible as time passed.
  ///
  /// A local watermark above `ceiling` is reset to that effective value — the one documented
  /// exception to forward-only (AUR-68 B2); capture has already rewritten this device's own entry
  /// in the record as an ordinary newer write. Idempotent.
  func reconcileWatermarks(from shadows: SyncShadowStore, ceiling: Date) throws {
    var settingsRecord: SettingsRecord?
    var feedRecords: [String: FeedRecord] = [:]
    for record in try shadows.records(of: .settings) + shadows.records(of: .feed) {
      switch record {
      case .settings(let value): settingsRecord = value
      case .feed(let value): feedRecords[value.feedURL] = value
      default: throw SyncShadowError.kindMismatch(record.key)
      }
    }

    let globalSynced = settingsRecord?.globalMarkAllReadBefore.effectiveValue(ceiling: ceiling)
    let settings =
      globalSynced != nil
      ? try SyncStoreSchema.settings(in: context) : try SyncStoreSchema.existingSettings(in: context)
    if let settings, !settings.resetImplausibleGlobalMarkAllRead(ceiling: ceiling, to: globalSynced),
      let globalSynced, settings.globalMarkAllReadBefore.map({ $0 < globalSynced }) ?? true
    {
      settings.advanceGlobalMarkAllRead(to: globalSynced)
    }

    for feed in try context.fetch(FetchDescriptor<Feed>()) {
      let record = feedRecords[feed.normalizedURL]
      let synced = record?.markAllReadBefore.effectiveValue(ceiling: ceiling)
      if feed.resetImplausibleMarkAllRead(ceiling: ceiling, to: synced) { continue }
      guard let synced, feed.markAllReadBefore.map({ $0 < synced }) ?? true else { continue }
      feed.advanceMarkAllRead(to: synced)
    }
  }

  private func insertReferenceItemIfMissing(itemID: String, reference: ItemReference) throws {
    var descriptor = FetchDescriptor<Item>(predicate: #Predicate { $0.id == itemID })
    descriptor.fetchLimit = 1
    guard try context.fetch(descriptor).isEmpty else { return }
    context.insert(
      Item(
        id: itemID,
        title: reference.title,
        link: reference.link,
        published: reference.published,
        updatedAt: reference.updatedAt,
        summary: reference.summary,
        retentionStatus: .referenceOnly,
        feed: try feed(reference.feedURL)
      )
    )
  }

  // MARK: - Lookups

  private static func changedAt(_ stamp: SyncStamp) -> Date? {
    stamp.isBaseline ? nil : stamp.date
  }

  private func feed(_ normalizedURL: String) throws -> Feed? {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == normalizedURL })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  /// Follows `mergedInto` forwards (chains included, cycle-safe) to a folder that exists locally.
  private func survivingFolder(for folderID: String, forwards: [String: String]) throws -> Folder? {
    for id in FolderForwarding.chain(from: folderID, forwards: forwards) {
      if let found = try folder(id) { return found }
    }
    return nil
  }

  private func folder(_ folderID: String) throws -> Folder? {
    var descriptor = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == folderID })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }
}
