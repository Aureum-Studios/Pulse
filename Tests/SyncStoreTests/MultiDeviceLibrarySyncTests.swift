import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-27 — subscribe / rename / folders / unsubscribe merging, tombstones and settings across
/// several devices sharing one fake cloud. Builds on `SyncEngineTests` (AUR-22), which already covers
/// basic propagation, same-feed-on-two-devices dedupe, stale edits vs. unsubscribe / folder-delete
/// tombstones, and three-device convergence; these add the concurrent races between those operations.
///
/// Edits are captured right after they happen (`captureLocalChanges()`), as the app does via
/// `SyncAvailabilityController.localChangesDidOccur()`, so stamps reflect edit time, not sync time.
@MainActor
struct MultiDeviceLibrarySyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"
  private let thirdFeedURL = "https://example.net/atom.xml"

  // MARK: - Rename

  @Test(arguments: [["A", "B", "C"], ["C", "B", "A"], ["B", "C", "A"]])
  func concurrentRenamesOfOneFeed_newestWinsWhateverTheSyncOrder(syncOrder: [String]) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let byID = Dictionary(uniqueKeysWithValues: zip(["A", "B", "C"], devices))
    try devices[0].subscribe(feedURL, title: "Example")
    try await world.syncAll(devices)

    // Offline renames, oldest on A, newest on C.
    for id in ["A", "B", "C"] {
      world.clock.advance()
      let device = try #require(byID[id])
      try #require(try device.feed(feedURL)).customTitle = "Renamed on \(id)"
      try device.engine.captureLocalChanges()
    }

    try await world.syncAll(syncOrder.compactMap { byID[$0] })

    for device in devices {
      #expect(try device.feed(feedURL)?.customTitle == "Renamed on C")
      #expect(try device.feed(feedURL)?.title == "Example", "a rename never touches the feed title")
    }
    try world.expectConverged(devices)
  }

  // MARK: - Folders

  @Test
  func folderRenameAndConcurrentFilingAndUnfilingOnOtherDevices_allSurvive() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])
    let news = try a.makeFolder("News")
    news.feeds.append(try a.subscribe(feedURL))
    try a.subscribe(otherFeedURL)
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance()
    let onA = try #require(try a.folder(id: news.id))
    onA.name = "Headlines"
    onA.sortOrder = 5
    try a.engine.captureLocalChanges()
    world.clock.advance()
    try #require(try b.folder(id: news.id)).feeds.append(try #require(try b.feed(otherFeedURL)))
    try b.engine.captureLocalChanges()
    world.clock.advance()
    try #require(try c.folder(id: news.id)).feeds.removeAll { $0.normalizedURL == feedURL }
    try c.engine.captureLocalChanges()

    try await world.syncAll([c, b, a])

    for device in devices {
      let folder = try #require(try device.folder(id: news.id))
      #expect(folder.name == "Headlines")
      #expect(folder.sortOrder == 5)
      #expect(folder.feeds.map(\.normalizedURL) == [otherFeedURL])
      #expect(try device.feed(feedURL)?.folders.isEmpty == true, "unfiled, still subscribed")
    }
    try world.expectConverged(devices)
  }

  @Test
  func membershipRemoveRacesWithRemoveAndReAdd_newerChangeWins() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let news = try a.makeFolder("News")
    news.feeds.append(try a.subscribe(feedURL))
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance()
    news.feeds.removeAll()
    try a.engine.captureLocalChanges()
    world.clock.advance()
    let onB = try #require(try b.folder(id: news.id))
    onB.feeds.removeAll()
    try b.engine.captureLocalChanges()
    world.clock.advance()
    onB.feeds.append(try #require(try b.feed(feedURL)))
    try b.engine.captureLocalChanges()

    try await world.syncAll([a, b])

    for device in devices {
      #expect(try device.folder(id: news.id)?.feeds.map(\.normalizedURL) == [feedURL])
    }
  }

  @Test
  func folderDeletedWhileAnotherDeviceFilesAFeedIntoIt_staysDeleted_andTheFeedStaysSubscribed() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let news = try a.makeFolder("News")
    news.feeds.append(try a.subscribe(feedURL))
    try a.subscribe(otherFeedURL)
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance()
    a.context.delete(news)
    try a.context.save()
    try a.engine.captureLocalChanges()
    // B files another feed into the folder *after* the delete (newer stamp, stale view).
    world.clock.advance()
    try #require(try b.folder(id: news.id)).feeds.append(try #require(try b.feed(otherFeedURL)))
    try b.engine.captureLocalChanges()

    try await world.syncAll([b, a])

    for device in devices {
      #expect(try device.folders().isEmpty, "a folder-delete tombstone is final")
      #expect(try device.feeds().map(\.normalizedURL) == [feedURL, otherFeedURL].sorted())
      #expect(try device.feeds().allSatisfy { $0.folders.isEmpty })
    }
  }

  // MARK: - Unsubscribe

  @Test
  func unsubscribeRacesWithFilingOnAnotherDevice_staysUnsubscribed_andAResubscribeConvergesUnfiled() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])
    try a.subscribe(feedURL, title: "Example")
    let later = try a.makeFolder("Later")
    try await world.syncAll(devices)

    world.clock.advance()
    try FeedUnsubscription.unsubscribe(try #require(try a.feed(feedURL)), in: a.context)
    try a.context.save()
    try a.engine.captureLocalChanges()
    world.clock.advance()
    let feedOnB = try #require(try b.feed(feedURL))
    feedOnB.customTitle = "Filed after the unsubscribe"
    try #require(try b.folder(id: later.id)).feeds.append(feedOnB)
    try b.engine.captureLocalChanges()

    try await world.syncAll([b, c, a])

    for device in devices {
      #expect(try device.feed(feedURL) == nil, "neither a rename nor a filing resurrects the feed")
      #expect(try device.folder(id: later.id) != nil, "unsubscribing never deletes folders")
    }

    // Only an explicit, newer subscribe brings it back; it comes back unfiled on every device.
    // That pins current behaviour, which the SPEC doesn't require either way. Whether a re-subscribe
    // should restore the feed's previous folders is an open product question (no issue filed yet).
    world.clock.advance()
    try c.subscribe(feedURL, title: "Example")
    try c.engine.captureLocalChanges()
    try await world.syncAll(devices)

    for device in devices {
      let back = try #require(try device.feed(feedURL))
      #expect(back.folders.isEmpty, "current behaviour: a re-subscribed feed is unfiled")
    }
    try world.expectConverged(devices)
  }

  // MARK: - Tombstones on a fresh device

  @Test
  func deviceJoiningAfterDeletes_bootstrapsOnlyLiveData_andPushesNothing() async throws {
    let world = SyncWorld()
    let a = try world.device("A")
    let news = try a.makeFolder("News")
    let old = try a.makeFolder("Old")
    news.feeds.append(try a.subscribe(feedURL, title: "One"))
    news.feeds.append(try a.subscribe(otherFeedURL, title: "Two"))
    old.feeds.append(try a.subscribe(thirdFeedURL, title: "Three"))
    try a.context.save()
    try await a.sync()

    world.clock.advance()
    try FeedUnsubscription.unsubscribe(try #require(try a.feed(otherFeedURL)), in: a.context)
    a.context.delete(old)
    news.feeds.removeAll { $0.normalizedURL == feedURL }
    try a.context.save()
    try await a.sync()

    let late = try world.device("LATE")
    let report = try await late.sync()

    #expect(report.pushed == 0, "a device with no local edits has nothing to push")
    #expect(try late.feeds().map(\.normalizedURL) == [feedURL, thirdFeedURL].sorted())
    #expect(try late.folders().map(\.name) == ["News"])
    #expect(try late.folder(id: news.id)?.feeds.isEmpty == true)
    #expect(try late.feeds().allSatisfy { $0.folders.isEmpty })
    try world.expectConverged([a, late])
    // Tombstones stay in the cloud so other stale devices still learn about the deletes.
    let unsubscribed = try await world.cloud.records(of: .feed).compactMap { record -> FeedRecord? in
      guard case .feed(let feed) = record, feed.feedURL == otherFeedURL else { return nil }
      return feed
    }
    #expect(unsubscribed.map(\.isSubscribed.value) == [false])
    #expect(try await late.sync() == SyncEngine.Report(fetched: 0, applied: 0, pushed: 0))
  }

  // MARK: - Settings

  @Test
  func settingsEditedOnDifferentDevicesMergeFieldByField() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])

    world.clock.advance()
    try SyncStoreSchema.settings(in: a.context).textSize = 1.3
    try a.engine.captureLocalChanges()
    world.clock.advance()
    try SyncStoreSchema.settings(in: b.context).refreshIntervalSeconds = 1800
    try b.engine.captureLocalChanges()
    world.clock.advance()
    let onC = try SyncStoreSchema.settings(in: c.context)
    onC.todaySectioningMode = .both
    onC.showUnreadBadge = false
    try c.engine.captureLocalChanges()

    try await world.syncAll([c, a, b])

    for device in devices {
      let settings = try #require(try device.settings())
      #expect(settings.textSize == 1.3)
      #expect(settings.refreshIntervalSeconds == 1800)
      #expect(settings.todaySectioningMode == .both)
      #expect(settings.showUnreadBadge == false)
    }
    #expect(try await world.cloud.records(of: .settings).count == 1)
  }

  @Test
  func freshInstallDefaultsNeverOverwriteSyncedPreferences_butAnExplicitResetToDefaultSyncs() async throws {
    let world = SyncWorld()
    let a = try world.device("A")
    try SyncStoreSchema.settings(in: a.context).refreshIntervalSeconds = 900
    try SyncStoreSchema.settings(in: a.context).textSize = 1.5
    try await a.sync()

    // A new device creates its Settings row with defaults at launch, then syncs later.
    world.clock.advance()
    let fresh = try world.device("FRESH")
    _ = try SyncStoreSchema.settings(in: fresh.context)
    try fresh.context.save()
    try fresh.engine.captureLocalChanges()
    try await fresh.sync()
    try await a.sync()

    for device in [a, fresh] {
      #expect(try device.settings()?.refreshIntervalSeconds == 900)
      #expect(try device.settings()?.textSize == 1.5)
    }

    // Choosing the default value again is a real edit and must propagate.
    world.clock.advance()
    try #require(try fresh.settings()).textSize = Settings.defaultTextSize
    try fresh.context.save()
    try await fresh.sync()
    try await a.sync()
    #expect(try a.settings()?.textSize == Settings.defaultTextSize)
    #expect(try a.settings()?.refreshIntervalSeconds == 900)
  }
}
