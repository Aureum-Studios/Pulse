import Foundation
import SwiftData
import SyncAvailability
import Testing
@testable import SyncStore

/// AUR-27 — "works with sync unavailable (signed out or no iCloud) without data loss, and resumes
/// when sync returns" at the transport level. `SyncAvailabilityEngineTests` (AUR-26) cover the
/// controller's sign-out / offline / account-switch transitions; these drive the engine through
/// one device going offline while others keep syncing, transport failures at each step of a round,
/// an edit made while a fetch is in flight, a partial push, and an app relaunch with edits still pending.
@MainActor
struct SyncUnavailableNoDataLossTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"
  private let thirdFeedURL = "https://example.net/atom.xml"
  private let itemID = "https://example.com/feed.xml|guid-1"

  @Test
  func fetchFailure_changesNothingLocally_andKeepsEveryCapturedEdit() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try b.subscribe(otherFeedURL, title: "From B")
    try await b.sync()

    try a.subscribe(feedURL, title: "Mine")
    try a.editState(itemID).markStarred(at: world.clock.now)
    try a.context.save()
    let before = try world.librarySummary(a)
    try await world.link("A").failNextFetch()

    await #expect(throws: DeviceLink.Failure.injectedFetchFailure) { try await a.sync() }

    #expect(try world.librarySummary(a) == before, "nothing applied, nothing lost")
    #expect(try a.pendingChangeCount() == 2)
    try await world.syncAll(devices)
    try world.expectConverged(devices)
    #expect(try b.feed(feedURL)?.title == "Mine")
    #expect(try a.feed(otherFeedURL)?.title == "From B")
    #expect(try a.pendingChangeCount() == 0)
  }

  @Test
  func pushFailureAfterASuccessfulFetch_appliesRemoteChanges_andKeepsLocalEditsPending() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try b.subscribe(otherFeedURL, title: "From B")
    try await b.sync()

    try a.subscribe(feedURL, title: "Mine")
    try await world.link("A").failNextPush()
    await #expect(throws: DeviceLink.Failure.injectedPushFailure) { try await a.sync() }

    #expect(try a.feed(otherFeedURL)?.title == "From B", "the fetched half of the round is kept")
    #expect(try a.feed(feedURL)?.title == "Mine")
    #expect(try a.pendingChangeCount() == 1)
    #expect(try await world.cloud.records(of: .feed).count == 1)

    let retry = try await a.sync()
    #expect(retry.fetched == 0, "the change token advanced with the applied fetch")
    #expect(retry.pushed == 1)
    try await b.sync()
    try world.expectConverged(devices)
  }

  /// `SyncEngine.sync()` re-captures local changes after the fetch returns. Without that, an edit the
  /// user makes while the fetch is in flight is unstamped when the (older) remote records are applied,
  /// so it is overwritten and lost on every device.
  @Test
  func editMadeWhileAFetchIsInFlight_isCapturedBeforeRemoteRecordsApply_andWinsEverywhere() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try a.subscribe(feedURL, title: "Example")
    try a.editState(itemID).markStarred(at: world.clock.now)
    try a.context.save()
    try await world.syncAll(devices)

    // B's older edits reach the cloud first: a rename, and a read on the starred item.
    world.clock.advance()
    try #require(try b.feed(feedURL)).customTitle = "From B"
    try #require(try b.itemState(itemID)).markRead(at: world.clock.now)
    try b.context.save()
    try b.engine.captureLocalChanges()
    try await b.sync()

    // A's next round fetches B's records; while that fetch is in flight the user renames the feed
    // and unstars the item on A.
    let feedOnA = try #require(try a.feed(feedURL))
    let stateOnA = try #require(try a.itemState(itemID))
    let clock = world.clock
    try await world.link("A").duringNextFetch {
      clock.advance()
      feedOnA.customTitle = "Typed on A during fetch"
      stateOnA.markStarred(false, at: clock.now)
    }
    try await a.sync()
    try await world.syncAll(devices)

    for (name, device) in [("A", a), ("B", b)] {
      #expect(try device.feed(feedURL)?.customTitle == "Typed on A during fetch", "on \(name)")
      let state = try #require(try device.itemState(itemID))
      #expect(state.isStarred == false, "A's in-flight unstar survives on \(name)")
      #expect(state.isRead == true, "B's older read still merges field by field on \(name)")
    }
    #expect(try a.pendingChangeCount() == 0)
    try world.expectConverged(devices)
  }

  @Test
  func partialPush_isRetriedWholesale_withoutDuplicatesOrLoss() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let folder = try a.makeFolder("News")
    for url in [feedURL, otherFeedURL, thirdFeedURL] { folder.feeds.append(try a.subscribe(url)) }
    try SyncStoreSchema.settings(in: a.context).textSize = 1.2
    try a.context.save()
    try a.engine.captureLocalChanges()
    let pending = try a.pendingChangeCount()
    #expect(pending == 8)  // settings + 3 feeds + folder + 3 memberships

    try await world.link("A").failNextPush(afterStoring: 3)
    await #expect(throws: DeviceLink.Failure.injectedPushFailure) { try await a.sync() }
    #expect(try a.pendingChangeCount() == pending, "nothing is marked pushed until a push succeeds")

    try await a.sync()
    try await b.sync()
    #expect(try a.pendingChangeCount() == 0)
    var cloudRecords = 0
    for kind in SyncRecordKind.allCases { cloudRecords += try await world.cloud.records(of: kind).count }
    #expect(cloudRecords == pending, "one record per key: the retry merged, never duplicated")
    try world.expectConverged(devices)
  }

  @Test
  func oneDeviceOfflineForDays_editingEveryKindOfData_convergesWithTheOthersWithoutLoss() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])
    let news = try a.makeFolder("News")
    news.feeds.append(try a.subscribe(feedURL, title: "Example"))
    try a.subscribe(otherFeedURL, title: "Other")
    try a.keep(itemID, in: try #require(try a.feed(feedURL)), title: "Story")
    try a.context.save()
    try await world.syncAll(devices)

    try await world.link("A").setOnline(false)
    // A, offline: renames, files, unsubscribes, subscribes, stars, changes a setting.
    world.clock.advance()
    try #require(try a.feed(feedURL)).customTitle = "Renamed offline"
    let later = try a.makeFolder("Later")
    later.feeds.append(try #require(try a.feed(otherFeedURL)))
    try a.subscribe(thirdFeedURL, title: "Third")
    try a.editState(itemID).markStarred(at: world.clock.now)
    try SyncStoreSchema.settings(in: a.context).refreshIntervalSeconds = 7200
    try a.context.save()
    try a.engine.captureLocalChanges()
    for _ in 0..<3 {
      world.clock.advance(seconds: 24 * 3600)
      await #expect(throws: DeviceLink.Failure.offline) { try await a.sync() }
    }
    // Meanwhile B and C keep editing and syncing.
    try #require(try b.folder(id: news.id)).name = "Headlines"
    try b.editState(itemID).markRead(at: world.clock.now)
    try b.context.save()
    try await b.sync()
    world.clock.advance()
    try FeedUnsubscription.unsubscribe(try #require(try c.feed(otherFeedURL)), in: c.context)
    try SyncStoreSchema.settings(in: c.context).textSize = 0.9
    try c.context.save()
    try await c.sync()

    #expect(try a.pendingChangeCount() > 0)
    try await world.link("A").setOnline(true)
    try await world.syncAll(devices)

    let library = try world.expectConverged(devices)
    for device in devices {
      #expect(try device.feed(feedURL)?.customTitle == "Renamed offline")
      #expect(try device.feed(feedURL)?.folders.map(\.name) == ["Headlines"])
      #expect(try device.feed(thirdFeedURL)?.title == "Third")
      #expect(try device.feed(otherFeedURL) == nil, "C's newer unsubscribe beats A's older filing")
      #expect(try device.folders().map(\.name).sorted() == ["Headlines", "Later"])
      let state = try #require(try device.itemState(itemID))
      #expect(state.isStarred && state.isRead)
      #expect(try device.settings()?.refreshIntervalSeconds == 7200)
      #expect(try device.settings()?.textSize == 0.9)
    }
    #expect(library.contains("custom=Renamed offline"))
    #expect(try a.pendingChangeCount() == 0)
  }

  @Test
  func editsPendingWhileOffline_surviveAnAppRelaunch_andPushWhenTheNetworkReturns() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try await world.link("A").setOnline(false)
    try a.subscribe(feedURL, title: "Offline subscribe")
    try a.editState(itemID).markSavedForLater(at: world.clock.now)
    try a.context.save()
    await #expect(throws: DeviceLink.Failure.offline) { try await a.sync() }
    let pending = try a.pendingChangeCount()
    #expect(pending == 2)

    // Relaunch: a new context and engine over the same store, still offline.
    let clock = world.clock
    let relaunched = SyncEngine(
      context: ModelContext(a.container), transport: try world.link("A"), deviceID: "A", now: { clock.now })
    #expect(try relaunched.pendingChangeCount() == pending)
    #expect(try relaunched.captureLocalChanges() == 0, "nothing re-stamped on relaunch")

    try await world.link("A").setOnline(true)
    let report = try await relaunched.sync()
    #expect(report.pushed == pending)
    try await b.sync()
    #expect(try b.feed(feedURL)?.title == "Offline subscribe")
    #expect(try b.itemState(itemID)?.isSavedForLater == true)
  }

  @Test
  func signedOutDeviceKeepsUnsubscribingAndPurging_thenResumesWithoutLosingKeptItems() async throws {
    let clock = TestClock()
    let accounts = FakeICloudAccounts()
    let phone = try AvailabilityDevice("phone", accounts: accounts, account: .available(accountID: "A"), clock: clock)
    let mac = try AvailabilityDevice("mac", accounts: accounts, account: .available(accountID: "A"), clock: clock)
    await phone.controller.start()
    await mac.controller.start()

    let feed = Feed(normalizedURL: feedURL, title: "Example")
    phone.context.insert(feed)
    let published = clock.now
    phone.context.insert(
      Item(id: itemID, title: "Keep me", link: "https://example.com/keep", published: published,
        contentHTML: "<p>body</p>", feed: feed))
    let state = ItemState(itemID: itemID)
    state.markStarred(at: clock.now)
    phone.context.insert(state)
    try phone.context.save()
    await phone.controller.localChangesDidOccur()
    await mac.controller.syncNow()
    #expect(try mac.feed(feedURL) != nil)

    // Signed out: unsubscribe and a storage-pressure purge, both local-only for now.
    await phone.setAccount(.noAccount)
    clock.advance(seconds: 40 * 24 * 3600)
    try FeedUnsubscription.unsubscribe(feed, in: phone.context)
    try ContentRetention.run(in: phone.context, now: clock.now, storagePressure: true)
    try phone.context.save()
    await phone.controller.localChangesDidOccur()
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.pendingChangeCount == 1)
    #expect(try mac.feed(feedURL) != nil, "nothing reached the cloud while signed out")

    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.pendingChangeCount == 0)
    await mac.controller.syncNow()

    for device in [phone, mac] {
      #expect(try device.feed(feedURL) == nil)
      let kept = try #require(try device.context.fetch(FetchDescriptor<Item>()).first { $0.id == itemID })
      #expect(kept.title == "Keep me")
      #expect(kept.feed == nil)
      let keptState = try #require(try device.context.fetch(FetchDescriptor<ItemState>()).first)
      #expect(keptState.isStarred)
    }
  }
}
