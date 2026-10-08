import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// Multi-device sync behaviour through the SyncStore seam: in-memory stores + a shared fake cloud.
@MainActor
struct SyncEngineTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"

  private struct World {
    let cloud = FakeSyncTransport()
    let clock = TestClock()

    @MainActor
    func device(_ id: String, skew: TimeInterval = 0) throws -> SimulatedDevice {
      try SimulatedDevice(id, cloud: cloud, clock: clock, skew: skew)
    }
  }

  // MARK: - What syncs

  @Test
  func feedsFoldersMembershipsSettingsAndItemStatePropagateToEveryDevice() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let c = try world.device("C")

    let feed = try a.subscribe(feedURL, title: "Example")
    feed.customTitle = "My Example"
    feed.siteURL = "https://example.com"
    feed.iconURL = "https://example.com/icon.png"
    feed.format = .atom
    let folder = try a.makeFolder("News", sortOrder: 2)
    folder.feeds.append(feed)
    let settings = try SyncStoreSchema.settings(in: a.context)
    settings.refreshIntervalSeconds = 900
    settings.textSize = 1.25
    settings.showUnreadBadge = false
    settings.todaySectioningMode = .folder
    let state = ItemState(itemID: "\(feedURL)|guid-1")
    state.markRead(at: world.clock.now)
    a.context.insert(state)
    try a.context.save()

    try await a.sync()
    try await b.sync()
    try await c.sync()

    for device in [b, c] {
      let synced = try #require(try device.feed(feedURL))
      #expect(synced.title == "Example")
      #expect(synced.customTitle == "My Example")
      #expect(synced.siteURL == "https://example.com")
      #expect(synced.iconURL == "https://example.com/icon.png")
      #expect(synced.format == .atom)
      let syncedFolder = try #require(try device.folder(id: folder.id))
      #expect(syncedFolder.name == "News")
      #expect(syncedFolder.sortOrder == 2)
      #expect(syncedFolder.feeds.map(\.normalizedURL) == [feedURL])
      let syncedSettings = try #require(try device.settings())
      #expect(syncedSettings.refreshIntervalSeconds == 900)
      #expect(syncedSettings.textSize == 1.25)
      #expect(syncedSettings.showUnreadBadge == false)
      #expect(syncedSettings.todaySectioningMode == .folder)
      let syncedState = try #require(try device.itemState("\(feedURL)|guid-1"))
      #expect(syncedState.isRead)
      #expect(syncedState.readChangedAt == world.clock.now)
      #expect(try device.syncedLibrary() == a.syncedLibrary())
    }
  }

  @Test
  func httpValidatorsFetchHealthAndItemContentNeverLeaveTheDevice() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")

    let feed = Feed(
      normalizedURL: feedURL,
      title: "Example",
      etag: "\"etag-secret-123\"",
      lastModified: "Wed, 07 Oct 2026 15:00:00 GMT",
      lastSuccessfulFetch: world.clock.now,
      health: .failing
    )
    a.context.insert(feed)
    let itemID = "\(feedURL)|guid-1"
    a.context.insert(
      Item(
        id: itemID,
        title: "Hello",
        link: "https://example.com/hello",
        author: "Ada Author",
        summary: "Short summary",
        contentHTML: "<p>SECRET-CONTENT-BODY</p>",
        imageURL: "https://example.com/secret-image.png",
        feed: feed
      )
    )
    let state = ItemState(itemID: itemID)
    state.markStarred(at: world.clock.now)
    a.context.insert(state)
    try a.context.save()

    try await a.sync()
    try await b.sync()

    let wire = await world.cloud.pushedText()
    #expect(wire.contains("example.com"), "sanity: the subscription itself is on the wire")
    for secret in [
      "etag-secret-123", "07 Oct 2026 15:00:00", "SECRET-CONTENT-BODY", "Ada Author", "secret-image.png",
      "failing", "lastSuccessfulFetch", "contentHTML",
    ] {
      #expect(!wire.contains(secret), "\(secret) leaked to the cloud")
    }

    let synced = try #require(try b.feed(feedURL))
    #expect(synced.etag == nil)
    #expect(synced.lastModified == nil)
    #expect(synced.lastSuccessfulFetch == nil)
    #expect(synced.health == .healthy)
    let item = try #require(try b.item(itemID))
    #expect(item.contentHTML == nil)
    #expect(item.author == nil)
    #expect(item.imageURL == nil)

    // B's own fetch state stays B's own.
    synced.etag = "\"b-etag\""
    synced.health = .degraded
    try b.context.save()
    try await b.sync()
    try await a.sync()
    let onA = try #require(try a.feed(feedURL))
    #expect(onA.etag == "\"etag-secret-123\"")
    #expect(onA.health == .failing)
  }

  @Test
  func defaultItemStateIsNotSynced_butClearingASyncedFlagIs() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let itemID = "\(feedURL)|guid-1"

    let state = ItemState(itemID: itemID)
    a.context.insert(state)
    a.context.insert(ItemState(itemID: "\(feedURL)|guid-2"))
    try a.context.save()
    try await a.sync()
    #expect(try await world.cloud.records(of: .itemState).isEmpty)

    world.clock.advance()
    state.markRead(at: world.clock.now)
    try a.context.save()
    try await a.sync()
    try await b.sync()
    #expect(try await world.cloud.records(of: .itemState).count == 1)
    #expect(try b.itemState(itemID)?.isRead == true)
    #expect(try b.itemState("\(feedURL)|guid-2") == nil)

    world.clock.advance()
    state.markRead(false, at: world.clock.now)
    try a.context.save()
    try await a.sync()
    try await b.sync()
    #expect(try b.itemState(itemID)?.isRead == false)
  }

  @Test
  func starredAndSavedItemsSyncReferenceMetadataForRefetch() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")

    let feed = try a.subscribe(feedURL, title: "Example")
    let published = Date(timeIntervalSince1970: 1_799_000_000)
    let updatedAt = Date(timeIntervalSince1970: 1_799_000_500)
    let starredID = "\(feedURL)|starred"
    let savedID = "\(feedURL)|saved"
    a.context.insert(
      Item(
        id: starredID, title: "Starred story", link: "https://example.com/starred",
        published: published, updatedAt: updatedAt, summary: "Short summary",
        contentHTML: "<p>body</p>", feed: feed))
    a.context.insert(
      Item(
        id: savedID, title: "Saved story", link: "https://example.com/saved",
        summary: String(repeating: "x", count: ItemReference.maximumSummaryLength + 1),
        contentHTML: "<p>body</p>", feed: feed))
    a.context.insert(Item(id: "\(feedURL)|plain", title: "Just read", feed: feed))
    let starred = ItemState(itemID: starredID)
    starred.markStarred(at: world.clock.now)
    let saved = ItemState(itemID: savedID)
    saved.markSavedForLater(at: world.clock.now)
    let plain = ItemState(itemID: "\(feedURL)|plain")
    plain.markRead(at: world.clock.now)
    [starred, saved, plain].forEach(a.context.insert)
    try a.context.save()

    try await a.sync()
    try await b.sync()

    let bFeed = try #require(try b.feed(feedURL))
    let reference = try #require(try b.item(starredID))
    #expect(reference.retentionStatus == .referenceOnly)
    #expect(reference.title == "Starred story")
    #expect(reference.link == "https://example.com/starred")
    #expect(reference.published == published)
    #expect(reference.updatedAt == updatedAt)
    #expect(reference.summary == "Short summary")
    #expect(reference.contentHTML == nil)
    #expect(reference.feed?.normalizedURL == bFeed.normalizedURL)
    #expect(try b.itemState(starredID)?.isStarred == true)

    let savedReference = try #require(try b.item(savedID))
    #expect(savedReference.title == "Saved story")
    #expect(savedReference.summary == nil, "long summaries are dropped, not truncated")
    #expect(try b.itemState(savedID)?.isSavedForLater == true)

    // Read-only state syncs, but needs no reference item: B fetches its own content.
    #expect(try b.itemState("\(feedURL)|plain")?.isRead == true)
    #expect(try b.item("\(feedURL)|plain") == nil)
  }

  // MARK: - Conflict policy

  @Test
  func perFieldLastWriterWins_concurrentEditsToDifferentFieldsBothSurvive() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    try a.subscribe(feedURL, title: "Example")
    let folder = try a.makeFolder("Tech")
    try await a.sync()
    try await b.sync()

    // Concurrent, offline: A renames the feed while B files it into a folder.
    world.clock.advance()
    try #require(try a.feed(feedURL)).customTitle = "Renamed by A"
    try a.context.save()
    let bFolder = try #require(try b.folder(id: folder.id))
    bFolder.feeds.append(try #require(try b.feed(feedURL)))
    try b.context.save()

    try await a.sync()
    try await b.sync()
    try await a.sync()

    for device in [a, b] {
      let feed = try #require(try device.feed(feedURL))
      #expect(feed.customTitle == "Renamed by A")
      #expect(feed.folders.map(\.id) == [folder.id])
    }
  }

  @Test
  func perFieldLastWriterWins_sameFieldNewerWriteWinsRegardlessOfSyncOrder() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")

    try SyncStoreSchema.settings(in: a.context).textSize = 1.5
    try a.engine.captureLocalChanges()
    world.clock.advance()
    try SyncStoreSchema.settings(in: b.context).textSize = 2.0
    try b.engine.captureLocalChanges()

    // The newer write syncs first; the older one arriving later must still lose.
    try await b.sync()
    try await a.sync()
    try await b.sync()

    #expect(try a.settings()?.textSize == 2.0)
    #expect(try b.settings()?.textSize == 2.0)
  }

  @Test
  func editAfterSeeingRemoteValueWins_evenWhenDeviceClockLags() async throws {
    let world = World()
    let a = try world.device("A")
    let slow = try world.device("SLOW", skew: -3600)

    try SyncStoreSchema.settings(in: a.context).refreshIntervalSeconds = 900
    try await a.sync()
    try await slow.sync()
    #expect(try slow.settings()?.refreshIntervalSeconds == 900)

    try #require(try slow.settings()).refreshIntervalSeconds = 1800
    try slow.context.save()
    try await slow.sync()
    try await a.sync()

    #expect(try a.settings()?.refreshIntervalSeconds == 1800)
  }

  @Test
  func sameNormalizedFeedSubscribedOnTwoDevicesMergesIntoOne() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")

    let onA = try a.subscribe(feedURL, title: "Example")
    onA.customTitle = "From A"
    try a.context.save()
    try a.engine.captureLocalChanges()
    world.clock.advance()
    // B subscribes to the same feed later, offline, and files it into its own folder.
    let onB = try b.subscribe(feedURL, title: "Example")
    let reading = try b.makeFolder("Reading")
    reading.feeds.append(onB)
    try b.context.save()

    try await a.sync()
    try await b.sync()
    try await a.sync()

    #expect(try await world.cloud.records(of: .feed).count == 1)
    for device in [a, b] {
      #expect(try device.feeds().count == 1)
      let feed = try #require(try device.feed(feedURL))
      #expect(feed.customTitle == "From A", "B's never-set custom title must not wipe A's")
      #expect(feed.folders.map(\.name) == ["Reading"])
    }
  }

  // MARK: - Tombstones

  @Test
  func unsubscribeTombstonePropagatesAndBeatsStaleEdits() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let stale = try world.device("STALE")
    let folder = try a.makeFolder("News")
    folder.feeds.append(try a.subscribe(feedURL, title: "Example"))
    try a.subscribe(otherFeedURL)
    try a.context.save()
    for device in [a, b, stale] { try await device.sync() }

    // B renames (older), then A unsubscribes (newer).
    world.clock.advance()
    try #require(try b.feed(feedURL)).customTitle = "Older rename on B"
    try b.engine.captureLocalChanges()
    world.clock.advance()
    a.context.delete(try #require(try a.feed(feedURL)))
    try a.context.save()

    try await a.sync()
    try await b.sync()
    try await a.sync()
    #expect(try a.feed(feedURL) == nil)
    #expect(try b.feed(feedURL) == nil)

    // A device that slept through the unsubscribe edits the feed *after* it; still no resurrection.
    world.clock.advance()
    try #require(try stale.feed(feedURL)).customTitle = "Newer rename on a stale device"
    try stale.context.save()
    try await stale.sync()
    try await a.sync()
    try await b.sync()
    for device in [a, b, stale] {
      #expect(try device.feed(feedURL) == nil)
      #expect(try device.feed(otherFeedURL) != nil)
      #expect(try device.folders().map(\.name) == ["News"], "unsubscribing never deletes folders")
    }

    // Only an explicit, newer subscribe brings it back.
    world.clock.advance()
    try b.subscribe(feedURL, title: "Example")
    try await b.sync()
    try await a.sync()
    let back = try #require(try a.feed(feedURL))
    #expect(back.folders.isEmpty, "a re-subscribe starts unfiled")
  }

  @Test
  func folderDeleteTombstonePropagatesBeatsStaleEditsAndLeavesFeedsSubscribed() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let stale = try world.device("STALE")
    let folder = try a.makeFolder("News")
    folder.feeds.append(try a.subscribe(feedURL))
    folder.feeds.append(try a.subscribe(otherFeedURL))
    try a.context.save()
    for device in [a, b, stale] { try await device.sync() }

    world.clock.advance()
    try #require(try b.folder(id: folder.id)).name = "Older rename on B"
    try b.engine.captureLocalChanges()
    world.clock.advance()
    a.context.delete(folder)
    try a.context.save()

    try await a.sync()
    try await b.sync()
    try await a.sync()

    world.clock.advance()
    let staleFolder = try #require(try stale.folder(id: folder.id))
    staleFolder.name = "Newer rename on a stale device"
    staleFolder.sortOrder = 9
    try stale.context.save()
    try await stale.sync()
    try await a.sync()
    try await b.sync()

    for device in [a, b, stale] {
      #expect(try device.folders().isEmpty)
      #expect(try device.feeds().map(\.normalizedURL) == [feedURL, otherFeedURL].sorted())
      #expect(try device.feeds().allSatisfy { $0.folders.isEmpty })
    }
  }

  @Test
  func removingAFeedFromAFolderPropagatesWithoutUnsubscribing() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let folder = try a.makeFolder("News")
    folder.feeds.append(try a.subscribe(feedURL))
    try a.context.save()
    try await a.sync()
    try await b.sync()

    world.clock.advance()
    folder.feeds.removeAll()
    try a.context.save()
    try await a.sync()
    try await b.sync()

    let onB = try #require(try b.feed(feedURL))
    #expect(onB.folders.isEmpty)
    #expect(try b.folders().map(\.name) == ["News"])
  }

  // MARK: - Convergence

  @Test
  func threeDevicesConvergeAndResyncIsIdempotent() async throws {
    let world = World()
    let devices = try ["A", "B", "C"].map { try world.device($0) }
    let (a, b, c) = (devices[0], devices[1], devices[2])

    let news = try a.makeFolder("News")
    news.feeds.append(try a.subscribe(feedURL, title: "Example"))
    try a.context.save()
    try b.subscribe(otherFeedURL, title: "Other")
    let cState = ItemState(itemID: "\(feedURL)|1")
    cState.markStarred(at: world.clock.now)
    c.context.insert(cState)
    try SyncStoreSchema.settings(in: c.context).textSize = 1.1
    try c.context.save()
    for _ in 0..<2 {
      for device in devices { try await device.sync() }
    }

    world.clock.advance()
    try #require(try b.feed(feedURL)).customTitle = "B title"
    try #require(try c.folder(id: news.id)).sortOrder = 3
    let aState = try #require(try a.itemState("\(feedURL)|1"))
    aState.markRead(at: world.clock.now)
    try SyncStoreSchema.settings(in: a.context).showUnreadBadge = false
    for device in devices { try device.context.save() }

    for _ in 0..<2 {
      for device in devices { try await device.sync() }
    }
    let expected = try a.syncedLibrary()
    #expect(try b.syncedLibrary() == expected)
    #expect(try c.syncedLibrary() == expected)
    #expect(expected.contains("custom=B title"))
    #expect(expected.contains("#3"))
    #expect(expected.contains("r=true s=true"))

    for device in devices {
      let report = try await device.sync()
      #expect(report == SyncEngine.Report(fetched: 0, applied: 0, pushed: 0))
    }
    #expect(try a.syncedLibrary() == expected)
  }

  // MARK: - Kept items survive unsubscribe (story 64) and references stay stable

  private func cloudItemState(_ cloud: FakeSyncTransport, _ itemID: String) async throws -> ItemStateRecord {
    let records = try await cloud.records(of: .itemState)
    for case .itemState(let state) in records where state.itemID == itemID { return state }
    throw CloudRecordMissing(itemID: itemID)
  }

  private struct CloudRecordMissing: Error { let itemID: String }

  @Test
  func unsubscribeKeepsStarredAndSavedItemsOnEveryDevice() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let starredID = "\(feedURL)|starred"
    let savedID = "\(feedURL)|saved"
    let plainID = "\(feedURL)|plain"

    let onA = try a.subscribe(feedURL, title: "Example")
    try a.keep(starredID, in: onA, title: "Starred", starredAt: world.clock.now)
    try a.keep(savedID, in: onA, title: "Saved", savedAt: world.clock.now)
    a.context.insert(Item(id: plainID, title: "Plain", contentHTML: "<p>plain</p>", feed: onA))
    try a.context.save()
    // B fetched the feed itself too, so it holds its own full copies (not synced references).
    let onB = try b.subscribe(feedURL, title: "Example")
    b.context.insert(
      Item(
        id: starredID, title: "Starred", link: "https://example.com/Starred", summary: "About Starred",
        contentHTML: "<p>B copy</p>", feed: onB))
    b.context.insert(Item(id: plainID, title: "Plain", feed: onB))
    try b.context.save()
    try await a.sync()
    try await b.sync()
    let cloudBefore = try await cloudItemState(world.cloud, starredID)

    world.clock.advance()
    try FeedUnsubscription.unsubscribe(try #require(try a.feed(feedURL)), in: a.context)
    try a.context.save()
    for _ in 0..<3 {
      try await a.sync()
      try await b.sync()
    }

    for device in [a, b] {
      #expect(try device.feed(feedURL) == nil)
      #expect(try device.item(plainID) == nil, "unkept items go with the feed")
      let starred = try #require(try device.item(starredID), "starred item must survive the unsubscribe")
      #expect(starred.title == "Starred")
      #expect(starred.link == "https://example.com/Starred")
      #expect(starred.summary == "About Starred")
      #expect(starred.feed == nil)
      #expect(try device.itemState(starredID)?.isStarred == true)
      let saved = try #require(try device.item(savedID), "saved item must survive the unsubscribe")
      #expect(saved.title == "Saved")
      #expect(try device.itemState(savedID)?.isSavedForLater == true)
    }
    #expect(try a.item(starredID)?.contentHTML == "<p>body</p>", "local unsubscribe keeps cached content")
    #expect(try b.item(starredID)?.contentHTML == "<p>B copy</p>", "remote tombstone detaches, not deletes")
    #expect(try await cloudItemState(world.cloud, starredID) == cloudBefore, "cloud reference untouched")
  }

  @Test
  func keptItemsLostWithTheirFeedAreRestoredFromTheSyncedReference() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let starredID = "\(feedURL)|starred"
    let published = Date(timeIntervalSince1970: 1_799_000_000)
    let onA = try a.subscribe(feedURL, title: "Example")
    try a.keep(starredID, in: onA, title: "Starred", starredAt: world.clock.now).published = published
    try a.context.save()
    try await a.sync()
    try await b.sync()

    // A unsubscribes with a raw delete (cascade wipes the starred copy); B lost its copy too.
    world.clock.advance()
    a.context.delete(onA)
    try a.context.save()
    b.context.delete(try #require(try b.item(starredID)))
    try b.context.save()
    #expect(try a.item(starredID) == nil)

    try await a.sync()
    try await b.sync()

    for device in [a, b] {
      #expect(try device.feed(feedURL) == nil)
      let restored = try #require(try device.item(starredID))
      #expect(restored.retentionStatus == .referenceOnly)
      #expect(restored.title == "Starred")
      #expect(restored.link == "https://example.com/Starred")
      #expect(restored.published == published)
      #expect(restored.feed == nil)
    }
  }

  @Test
  func freshDeviceAfterUnsubscribeNeverPushesADegradedReference() async throws {
    let world = World()
    let a = try world.device("A")
    let starredID = "\(feedURL)|starred"
    let onA = try a.subscribe(feedURL, title: "Example")
    try a.keep(starredID, in: onA, title: "Starred", starredAt: world.clock.now)
    try await a.sync()
    world.clock.advance()
    try FeedUnsubscription.unsubscribe(onA, in: a.context)
    try a.context.save()
    try await a.sync()
    let cloudBefore = try await cloudItemState(world.cloud, starredID)
    #expect(cloudBefore.reference.value?.feedURL == feedURL)
    #expect(cloudBefore.reference.stamp.deviceID == "A")

    // C joins later: it only ever sees the item detached from any feed.
    let c = try world.device("C")
    var pushedByC: [Int] = []
    for _ in 0..<3 {
      world.clock.advance()
      pushedByC.append(try await c.sync().pushed)
      try await a.sync()
    }

    let onC = try #require(try c.item(starredID))
    #expect(onC.feed == nil)
    #expect(onC.title == "Starred")
    #expect(pushedByC == [0, 0, 0])
    #expect(try await cloudItemState(world.cloud, starredID) == cloudBefore)
  }

  @Test
  func divergentLocalItemCopiesConvergeAndStopPushing() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")
    let starredID = "\(feedURL)|starred"

    // Both devices fetched their own, slightly different copy of the same item and starred it.
    try a.keep(
      starredID, in: try a.subscribe(feedURL), title: "Copy A",
      updatedAt: Date(timeIntervalSince1970: 1_799_000_000), starredAt: world.clock.now)
    world.clock.advance()
    try b.keep(
      starredID, in: try b.subscribe(feedURL), title: "Copy B",
      updatedAt: Date(timeIntervalSince1970: 1_799_009_999), starredAt: world.clock.now)

    var pushed: [Int] = []
    for round in 0..<10 {
      world.clock.advance()
      pushed.append(try await (round.isMultiple(of: 2) ? a : b).sync().pushed)
    }

    #expect(pushed.dropFirst(3).allSatisfy { $0 == 0 }, "pushes per round: \(pushed)")
    let referenceOnA = try #require(try a.itemStateShadow(starredID)).reference
    let referenceOnB = try #require(try b.itemStateShadow(starredID)).reference
    #expect(referenceOnA == referenceOnB)
    #expect(try await cloudItemState(world.cloud, starredID).reference == referenceOnA)
    #expect(try a.syncedLibrary() == b.syncedLibrary())
    // Local copies are each device's own fetched content; sync doesn't overwrite them.
    #expect(try a.item(starredID)?.title == "Copy A")
    #expect(try b.item(starredID)?.title == "Copy B")
  }

  // MARK: - Re-entrancy

  @Test
  func overlappingSyncCallsAreRejected() async throws {
    let gate = GatedTransport()
    let container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    let engine = SyncEngine(context: ModelContext(container), transport: gate, deviceID: "A")

    let first = Task { try await engine.sync() }
    while !(await gate.isFetching) { await Task.yield() }
    await #expect(throws: SyncEngineError.syncAlreadyInProgress) { try await engine.sync() }
    await gate.release()
    #expect(try await first.value == SyncEngine.Report(fetched: 0, applied: 0, pushed: 0))
  }

  // MARK: - Offline

  @Test
  func offlineEditsAreKeptAndPushedWhenTheCloudComesBack() async throws {
    let world = World()
    let a = try world.device("A")
    let b = try world.device("B")

    await world.cloud.setReachable(false)
    try a.subscribe(feedURL, title: "Offline subscribe")
    await #expect(throws: FakeSyncTransport.Failure.self) { try await a.sync() }
    #expect(try a.feed(feedURL) != nil)

    await world.cloud.setReachable(true)
    try await a.sync()
    try await b.sync()
    #expect(try b.feed(feedURL)?.title == "Offline subscribe")
  }
}

/// Transport whose fetch suspends until released, to hold a sync round open.
private actor GatedTransport: SyncTransport {
  private var continuation: CheckedContinuation<Void, Never>?

  var isFetching: Bool { continuation != nil }

  func release() {
    continuation?.resume()
    continuation = nil
  }

  func push(_ records: [SyncRecord]) {}

  func fetchChanges(since token: SyncChangeToken?) async -> SyncChangeSet {
    await withCheckedContinuation { continuation = $0 }
    return SyncChangeSet(records: [], token: SyncChangeToken(data: Data()))
  }
}
