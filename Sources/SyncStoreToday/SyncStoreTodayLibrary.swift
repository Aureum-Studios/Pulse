import Foundation
import SwiftData
import SyncStore
import TodayComposer

/// Today's inputs read from SyncStore (AUR-55): the SwiftData rows mapped to TodayComposer's
/// value types, so the composer stays pure. Used by the widget bridge after each refresh; the
/// Today screen can use the same reader. Apple platforms only (SwiftData).
///
/// Mapping:
/// - Feeds: id = `normalizedURL`, title = `customTitle` (if non-blank) else `title`. A feed filed
///   in several folders is shown under one: the lowest `sortOrder`, then folder id.
/// - Items: only those whose `firstSeenAt` is at or after `now - window` (see
///   ``TodayLibraryProviding/todayInputs(now:)``). `isUnread` is
///   `ReadState.isUnread` (explicit state and both mark-all-read watermarks). Hidden items are
///   left out entirely, so they never appear even when read items are shown.
/// - Settings: sectioning from `Settings.todaySectioningMode`; window, caps and the read filter
///   are TodaySettings' defaults (Settings has no such fields yet). No Settings row = defaults.
@ModelActor
public actor SyncStoreTodayLibrary: TodayLibraryProviding {
  /// Settings and library from one read of the store (the Settings row is fetched once).
  public func todayInputs(now: Date) throws -> TodayInputs {
    let stored = try SyncStoreSchema.existingSettings(in: modelContext)
    let mode = stored?.todaySectioningMode ?? Settings.defaultTodaySectioningMode
    let settings = TodaySettings(sectioning: TodaySectioning(rawValue: mode.rawValue) ?? .time)
    let cutoff = now.addingTimeInterval(-settings.effectiveWindow)

    let feeds = try modelContext.fetch(FetchDescriptor<Feed>())
    let folders = try modelContext.fetch(FetchDescriptor<Folder>())
    let items = try modelContext.fetch(
      FetchDescriptor<Item>(predicate: #Predicate { $0.firstSeenAt >= cutoff }))
    let ids = items.map(\.id)
    let states = ids.isEmpty
      ? []
      : try modelContext.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { ids.contains($0.itemID) }))
    let stateByID = Dictionary(states.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })

    let library = TodayLibrarySnapshot(
      feeds: feeds.map(Self.todayFeed),
      folders: folders.map { TodayFolder(id: $0.id, name: $0.name) },
      items: items.compactMap { item in
        guard let feed = item.feed else { return nil }
        let state = stateByID[item.id]
        if state?.isHidden == true { return nil }
        return TodayItem(
          id: item.id, feedID: feed.normalizedURL, title: item.title, summary: item.summary,
          published: item.published, updatedAt: item.updatedAt, firstSeenAt: item.firstSeenAt,
          imageURL: item.imageURL,
          isUnread: ReadState.isUnread(item, state: state, settings: stored))
      })
    return TodayInputs(settings: settings, library: library)
  }

  static func todayFeed(_ feed: Feed) -> TodayFeed {
    let custom = feed.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
    let folder = feed.folders.min { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
    return TodayFeed(
      id: feed.normalizedURL,
      title: custom?.isEmpty == false ? custom : feed.title,
      folderID: folder?.id)
  }
}
