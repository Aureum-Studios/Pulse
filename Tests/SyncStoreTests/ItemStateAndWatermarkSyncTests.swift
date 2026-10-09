import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-27 — read / starred / saved / hidden state converging across devices (per-field LWW) and
/// mark-all-read watermarks (AUR-23) across devices.
///
/// **Known gaps, tracked in Linear:**
/// - AUR-68: `Feed.markAllReadBefore` and `Settings.globalMarkAllReadBefore` are not part of
///   `FeedRecord` / `SettingsRecord`, so a mark-all-read never leaves the device. The SPEC behaviour
///   ("after mark-all-read, the feed reports zero unread and syncs a watermark") is written below as
///   `withKnownIssue` tests. Once watermarks are in sync records (merged with `advanceMarkAllRead(to:)`
///   / `advanceGlobalMarkAllRead(to:)`, a max-register, never LWW), Swift Testing reports "known issue
///   was not recorded" and the wrappers get removed.
/// - AUR-66 (blocks AUR-68): an explicit mark-unread on an item with no prior `ItemState` never syncs.
///
/// Each `withKnownIssue` block holds one expectation, so a partial fix shows up. Tests outside
/// `withKnownIssue` pin behaviour that must hold both now and after the fixes.
@MainActor
struct ItemStateAndWatermarkSyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"
  private let itemID = "https://example.com/feed.xml|guid-1"

  // MARK: - Item state, last-writer-wins

  @Test(arguments: [true, false])
  func concurrentReadAndUnread_latestActionWinsWhicheverDeviceSyncsFirst(aSyncsFirst: Bool) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try a.editState(itemID).markRead(at: world.clock.now)
    try a.context.save()
    try await world.syncAll(devices)
    #expect(try b.itemState(itemID)?.isRead == true)

    // Offline on both: A marks unread at +60s; B marks unread at +30s and read again at +90s.
    let start = world.clock.now
    try b.editState(itemID).markRead(false, at: start.addingTimeInterval(30))
    try b.engine.captureLocalChanges()
    try a.editState(itemID).markRead(false, at: start.addingTimeInterval(60))
    try a.engine.captureLocalChanges()
    try b.editState(itemID).markRead(true, at: start.addingTimeInterval(90))
    try b.engine.captureLocalChanges()

    try await world.syncAll(aSyncsFirst ? [a, b] : [b, a])

    for device in devices {
      let state = try #require(try device.itemState(itemID))
      #expect(state.isRead)
      #expect(state.readChangedAt == start.addingTimeInterval(90))
    }
    try world.expectConverged(devices)
  }

  @Test
  func differentFlagsChangedOnDifferentDevices_allSurvive() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])
    try a.keep(itemID, in: try a.subscribe(feedURL), title: "Story")
    try await world.syncAll(devices)

    world.clock.advance()
    try a.editState(itemID).markStarred(at: world.clock.now)
    try a.engine.captureLocalChanges()
    world.clock.advance()
    try b.editState(itemID).markRead(at: world.clock.now)
    try b.engine.captureLocalChanges()
    world.clock.advance()
    let onC = try c.editState(itemID)
    onC.markSavedForLater(at: world.clock.now)
    onC.markHidden(at: world.clock.now)
    try c.engine.captureLocalChanges()

    try await world.syncAll([c, b, a])

    for device in devices {
      let state = try #require(try device.itemState(itemID))
      #expect(state.isStarred && state.isRead && state.isSavedForLater && state.isHidden)
    }
    try world.expectConverged(devices)
  }

  @Test(arguments: [true, false])
  func conflictingWritesInTheSameMillisecond_tieBreakByDeviceIDIdenticallyEverywhere(aSyncsFirst: Bool) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try a.keep(itemID, in: try a.subscribe(feedURL), title: "Story", starredAt: world.clock.now)
    try await world.syncAll(devices)

    // Offline, both devices write opposite read values stamped in the very same millisecond.
    let instant = world.clock.now.addingTimeInterval(60)
    try b.editState(itemID).markRead(true, at: instant.addingTimeInterval(-10))
    try b.engine.captureLocalChanges()
    try b.editState(itemID).markRead(false, at: instant)
    try b.engine.captureLocalChanges()
    try a.editState(itemID).markRead(true, at: instant)
    try a.engine.captureLocalChanges()

    try await world.syncAll(aSyncsFirst ? [a, b] : [b, a])

    // Equal time → the lexicographically higher device id ("B") wins, on both devices.
    for device in devices {
      #expect(try device.itemState(itemID)?.isRead == false)
      let stamp = try #require(try device.itemStateShadow(itemID)).isRead.stamp
      #expect(stamp == SyncStamp(milliseconds: SyncStamp.milliseconds(of: instant), deviceID: "B"))
    }
    try world.expectConverged(devices)
  }

  @Test
  func markUnreadAfterSeeingARemoteRead_winsEvenWhenThisDevicesClockLags() async throws {
    let world = SyncWorld()
    let a = try world.device("A")
    let slow = try world.device("SLOW", skew: -3600)
    try a.editState(itemID).markRead(at: world.clock.now)
    try a.context.save()
    try await a.sync()
    try await slow.sync()

    // The slow device's own clock says this happens an hour *before* A's read.
    try #require(try slow.itemState(itemID)).markRead(false, at: world.clock.now.addingTimeInterval(-3600 + 60))
    try slow.context.save()
    try await slow.sync()
    try await a.sync()

    #expect(try a.itemState(itemID)?.isRead == false)
    #expect(try slow.itemState(itemID)?.isRead == false)
  }

  // MARK: - Watermarks: behaviour that holds today and must keep holding

  @Test
  func localWatermarksSurviveSyncRoundsAndRemoteEditsToTheSameFeedAndSettings() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let feed = try a.subscribe(feedURL, title: "Example")
    let before = world.clock.now
    for index in 0..<3 {
      try a.insertFetchedItem("\(feedURL)|\(index)", in: feed, published: before, firstSeenAt: before)
    }
    let other = try a.subscribe(otherFeedURL)
    try a.insertFetchedItem("\(otherFeedURL)|0", in: other, published: before, firstSeenAt: before)
    try await world.syncAll(devices)

    world.clock.advance()
    let markedAt = world.clock.now
    feed.advanceMarkAllRead(to: markedAt)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: a.context, to: markedAt)
    try a.context.save()
    #expect(try a.unreadCount() == 0)

    // Another device renames the feed and changes settings; A applies those remote records.
    world.clock.advance()
    try #require(try b.feed(feedURL)).customTitle = "Renamed on B"
    try SyncStoreSchema.settings(in: b.context).textSize = 1.4
    try b.context.save()
    try await world.syncAll([a, b, a])

    let onA = try #require(try a.feed(feedURL))
    #expect(onA.customTitle == "Renamed on B")
    #expect(onA.markAllReadBefore == markedAt, "applying a remote FeedRecord must not reset the watermark")
    #expect(try a.settings()?.textSize == 1.4)
    #expect(try a.settings()?.globalMarkAllReadBefore == markedAt, "nor a remote SettingsRecord")
    #expect(try a.unreadCount() == 0)
    #expect(try a.context.fetchCount(FetchDescriptor<ItemState>()) == 0, "mark-all-read writes no per-item rows")
  }

  @Test
  func markUnreadAfterALocalMarkAllRead_syncsWhenTheItemAlreadyHadSyncedState() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let seen = world.clock.now
    let feedOnA = try a.subscribe(feedURL)
    try a.insertFetchedItem(itemID, in: feedOnA, published: seen, firstSeenAt: seen)
    try a.editState(itemID).markRead(at: seen)  // read explicitly once: a non-default, synced state
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance()
    feedOnA.advanceMarkAllRead(to: world.clock.now)
    world.clock.advance()
    try a.editState(itemID).markRead(false, at: world.clock.now)
    try a.context.save()
    try await world.syncAll([a, b])

    #expect(try a.unreadCount(feed: feedURL) == 1, "explicit unread after the watermark wins locally")
    let onB = try #require(try b.itemState(itemID))
    #expect(onB.isRead == false)
    #expect(onB.readChangedAt == world.clock.now, "the unread's time travels with it")
  }

  /// AUR-66, found by this suite: an explicit mark-unread on an item that never had state is
  /// all-default (`isRead == false`), so `SyncChangeCapture` produces no `ItemStateRecord` and its
  /// `readChangedAt` never leaves the device. Harmless while watermarks are device-local; once they
  /// sync, "mark unread after mark-all-read" would show unread here and read everywhere else.
  @Test
  func markUnreadAfterALocalMarkAllRead_onAnItemWithNoPriorState() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let seen = world.clock.now
    let feedOnA = try a.subscribe(feedURL)
    try a.insertFetchedItem(itemID, in: feedOnA, published: seen, firstSeenAt: seen)
    try await world.syncAll(devices)

    world.clock.advance()
    feedOnA.advanceMarkAllRead(to: world.clock.now)
    world.clock.advance()
    try a.editState(itemID).markRead(false, at: world.clock.now)
    try a.context.save()
    try await world.syncAll([a, b])

    #expect(try a.unreadCount(feed: feedURL) == 1, "explicit unread after the watermark wins locally")
    let readChangedAtOnB = try b.itemState(itemID)?.readChangedAt
    let itemStateRecordsInCloud = try await world.cloud.records(of: .itemState).count
    withKnownIssue("AUR-66: an all-default ItemState (explicit unread) produces no ItemStateRecord") {
      #expect(itemStateRecordsInCloud == 1)
    }
    withKnownIssue("AUR-66: so B never learns the unread's readChangedAt") {
      #expect(readChangedAtOnB == world.clock.now)
    }
  }

  // MARK: - Watermarks across devices (SPEC) — known gap until AUR-68 puts them in sync records

  @Test
  func perFeedMarkAllReadOnOneDevice_zeroesThatFeedsUnreadOnAnother() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let seen = world.clock.now
    for device in devices {
      let feed = try device.subscribe(feedURL)
      for index in 0..<5 {
        try device.insertFetchedItem("\(feedURL)|\(index)", in: feed, published: seen, firstSeenAt: seen)
      }
      let other = try device.subscribe(otherFeedURL)
      try device.insertFetchedItem("\(otherFeedURL)|0", in: other, published: seen, firstSeenAt: seen)
    }
    try await world.syncAll(devices)

    world.clock.advance()
    let markedAt = world.clock.now
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: markedAt)
    try a.context.save()
    try await world.syncAll(devices)

    #expect(try a.unreadCount(feed: feedURL) == 0)
    let watermarkOnB = try b.feed(feedURL)?.markAllReadBefore
    let unreadOnB = try b.unreadCount(feed: feedURL)
    withKnownIssue("AUR-68: Feed.markAllReadBefore is not in FeedRecord, so it never syncs") {
      #expect(watermarkOnB == markedAt)
    }
    withKnownIssue("AUR-68: without the synced watermark, B still counts the feed's items as unread") {
      #expect(unreadOnB == 0)
    }
    #expect(try b.unreadCount(feed: otherFeedURL) == 1, "other feeds are unaffected")
    #expect(try b.context.fetchCount(FetchDescriptor<ItemState>()) == 0, "never per-item rows")
  }

  @Test
  func globalMarkAllReadOnOneDevice_coversExistingAndNewlyArrivingItemsOnAnother() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let seen = world.clock.now
    let feedOnB = try b.subscribe(feedURL)
    try b.insertFetchedItem("\(feedURL)|old", in: feedOnB, published: seen, firstSeenAt: seen)
    try await world.syncAll(devices)

    world.clock.advance()
    let markedAt = world.clock.now
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: a.context, to: markedAt)
    try a.context.save()
    try await world.syncAll(devices)

    // Arrives on B after the watermark: dated before T → covered; dated after T → unread.
    world.clock.advance()
    try b.insertFetchedItem(
      "\(feedURL)|backfilled", in: feedOnB, published: seen.addingTimeInterval(1), firstSeenAt: world.clock.now)
    try b.insertFetchedItem("\(feedURL)|fresh", in: feedOnB, published: world.clock.now, firstSeenAt: world.clock.now)

    let globalOnB = try b.settings()?.globalMarkAllReadBefore
    let unreadOnB = try b.unreadCount()
    withKnownIssue("AUR-68: Settings.globalMarkAllReadBefore is not in SettingsRecord, so it never syncs") {
      #expect(globalOnB == markedAt)
    }
    withKnownIssue("AUR-68: without the synced global watermark, B still counts covered items as unread") {
      #expect(unreadOnB == 1, "only the item dated after the watermark")
    }
    #expect(
      try Set(UnreadQueries.unreadItems(in: b.context).map(\.id)).contains("\(feedURL)|fresh"),
      "an item newer than any watermark is unread either way")
  }

  @Test
  func watermarksMergeAsAMaxRegister_aStaleOrLowerWatermarkNeverRegresses() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    for device in devices { try device.subscribe(feedURL) }
    try await world.syncAll(devices)

    // B marks all read later in real time, A's (older) mark syncs last.
    let older = world.clock.now.addingTimeInterval(60)
    let newer = world.clock.now.addingTimeInterval(120)
    try #require(try b.feed(feedURL)).advanceMarkAllRead(to: newer)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: b.context, to: newer)
    try b.context.save()
    try await b.sync()
    world.clock.advance(seconds: 600)
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: older)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: a.context, to: older)
    try a.context.save()
    try await world.syncAll([a, b])

    // Forward guard: a remote value never moves B's watermark backward. Today these two can't fail,
    // because no watermark ever reaches B (AUR-68). Once watermarks sync, they pin the max-register
    // merge against an LWW regression. The local no-regress rule is covered by SyncStoreWatermarkTests.
    #expect(try b.feed(feedURL)?.markAllReadBefore == newer)
    #expect(try b.settings()?.globalMarkAllReadBefore == newer)
    let feedWatermarkOnA = try a.feed(feedURL)?.markAllReadBefore
    let globalOnA = try a.settings()?.globalMarkAllReadBefore
    withKnownIssue("AUR-68: the feed watermark doesn't sync, so A never learns B's newer one") {
      #expect(feedWatermarkOnA == newer)
    }
    withKnownIssue("AUR-68: the global watermark doesn't sync, so A never learns B's newer one") {
      #expect(globalOnA == newer)
    }
  }

  @Test
  func markUnreadOnAnotherDeviceAfterARemoteMarkAllRead_winsEverywhere() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let seen = world.clock.now
    for device in devices {
      try device.insertFetchedItem(itemID, in: try device.subscribe(feedURL), published: seen, firstSeenAt: seen)
    }
    try await world.syncAll(devices)

    world.clock.advance()
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: world.clock.now)
    try a.context.save()
    try await world.syncAll(devices)
    let unreadOnBAfterMarkAllRead = try b.unreadCount(feed: feedURL)
    withKnownIssue("AUR-68: B never receives A's watermark") {
      #expect(unreadOnBAfterMarkAllRead == 0)
    }

    world.clock.advance()
    try b.editState(itemID).markRead(false, at: world.clock.now)
    try b.context.save()
    try await world.syncAll([b, a])

    // Explicit unread strictly after the watermark wins on both devices.
    #expect(try b.unreadCount(feed: feedURL) == 1)
    let unreadOnA = try a.unreadCount(feed: feedURL)
    withKnownIssue("AUR-66: B's unread on an item with no prior state is all-default and never syncs") {
      #expect(unreadOnA == 1)
    }
  }
}
