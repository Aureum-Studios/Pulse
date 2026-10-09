import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-27 — the 30-day retention pass (AUR-24) driven by the suite's injected `TestClock`, on devices
/// that sync. `RetentionPassTests` covers the pass on one store (window boundary, idempotence, cache
/// size, clear cache); these cover what only shows up with several devices: the starred/saved
/// exemption follows *synced* state, and demotion or storage pressure never changes synced state,
/// references, or another device's content.
@MainActor
struct RetentionSyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let day: TimeInterval = 24 * 3600

  private func storyID(_ name: String) -> String { "\(feedURL)|\(name)" }

  @Test
  func injectedClockMovesItemsPastThe30DayWindow_andRetentionIsIdempotentPerDay() async throws {
    let world = SyncWorld()
    let a = try world.device("A")
    let feed = try a.subscribe(feedURL)
    let published = world.clock.now
    let item = try a.insertFetchedItem(storyID("story"), in: feed, published: published, firstSeenAt: published)

    var demotedOnDay: Int?
    for dayIndex in 1...31 {
      world.clock.advance(seconds: day)
      let first = try ContentRetention.run(in: a.context, now: world.clock.now)
      let second = try ContentRetention.run(in: a.context, now: world.clock.now)
      #expect(second.demotedItemIDs.isEmpty, "idempotent on day \(dayIndex)")
      if !first.demotedItemIDs.isEmpty, demotedOnDay == nil { demotedOnDay = dayIndex }
    }
    #expect(demotedOnDay == 31, "exactly 30 days old is still inside the window")
    #expect(item.retentionStatus == .referenceOnly)
    #expect(item.contentHTML == nil)
    #expect(item.title == "Title \(storyID("story"))")
  }

  @Test
  func starringOnOneDeviceExemptsAnotherDevicesCopy_andUnstarringReleasesIt() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let published = world.clock.now
    // Each device fetched the feed itself and holds its own full copy.
    for device in devices {
      let feed = try device.subscribe(feedURL)
      for name in ["starred", "saved", "plain"] {
        try device.insertFetchedItem(storyID(name), in: feed, published: published, firstSeenAt: published)
      }
    }
    try a.editState(storyID("starred")).markStarred(at: world.clock.now)
    try a.editState(storyID("saved")).markSavedForLater(at: world.clock.now)
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance(seconds: 45 * day)
    let onB = try ContentRetention.run(in: b.context, now: world.clock.now)

    #expect(onB.demotedItemIDs == [storyID("plain")])
    #expect(try b.item(storyID("starred"))?.contentHTML != nil, "exempt because A starred it")
    #expect(try b.item(storyID("saved"))?.retentionStatus == .full, "exempt because A saved it")

    // A unstars; B learns it through sync and its next pass reclaims the content.
    world.clock.advance()
    try #require(try a.itemState(storyID("starred"))).markStarred(false, at: world.clock.now)
    try a.context.save()
    try await world.syncAll(devices)
    let afterUnstar = try ContentRetention.run(in: b.context, now: world.clock.now)

    #expect(afterUnstar.demotedItemIDs == [storyID("starred")])
    #expect(try b.item(storyID("starred"))?.retentionStatus == .referenceOnly)
    #expect(try b.item(storyID("saved"))?.retentionStatus == .full)
  }

  @Test
  func storagePressureDropsKeptContentLocally_butSyncedStateReferencesAndOtherDevicesAreUntouched() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let published = world.clock.now
    let feedOnA = try a.subscribe(feedURL, title: "Example")
    try a.keep(storyID("starred"), in: feedOnA, title: "Starred", starredAt: world.clock.now).published = published
    try a.keep(storyID("saved"), in: feedOnA, title: "Saved", savedAt: world.clock.now).published = published
    try a.context.save()
    let feedOnB = try b.subscribe(feedURL, title: "Example")
    try b.insertFetchedItem(storyID("starred"), in: feedOnB, published: published, firstSeenAt: published)
    try await world.syncAll(devices)
    let cloudStatesBefore = try await world.cloudRecords(.itemState)
    let libraryBefore = try world.expectConverged(devices)

    world.clock.advance(seconds: 60 * day)
    let pressured = try ContentRetention.run(in: a.context, now: world.clock.now, storagePressure: true)
    #expect(pressured.demotedItemIDs == [storyID("saved"), storyID("starred")])
    #expect(try a.item(storyID("starred"))?.contentHTML == nil)

    let report = try await a.sync()
    #expect(report.pushed == 0, "content never syncs, so demotion has nothing to push")
    try await b.sync()

    #expect(try await world.cloudRecords(.itemState) == cloudStatesBefore, "states and references unchanged")
    for device in devices {
      #expect(try device.itemState(storyID("starred"))?.isStarred == true)
      #expect(try device.itemState(storyID("saved"))?.isSavedForLater == true)
      #expect(try world.librarySummary(device) == libraryBefore)
    }
    let keptOnA = try #require(try a.item(storyID("starred")), "demoted, never deleted")
    #expect(keptOnA.title == "Starred")
    #expect(keptOnA.link == "https://example.com/Starred")
    #expect(try b.item(storyID("starred"))?.retentionStatus == .full, "B's own copy is B's business")
  }

  @Test
  func keptItemsDetachedByUnsubscribeStayExempt_andReferenceOnlyCopiesAreLeftAlone() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let published = world.clock.now
    let feedOnA = try a.subscribe(feedURL, title: "Example")
    try a.keep(storyID("starred"), in: feedOnA, title: "Starred", starredAt: world.clock.now).published = published
    try a.context.save()
    try await world.syncAll(devices)
    #expect(try b.item(storyID("starred"))?.retentionStatus == .referenceOnly, "B only has the synced reference")

    world.clock.advance()
    try FeedUnsubscription.unsubscribe(feedOnA, in: a.context)
    try a.context.save()
    try await world.syncAll(devices)

    world.clock.advance(seconds: 90 * day)
    #expect(try ContentRetention.run(in: a.context, now: world.clock.now).demotedItemIDs.isEmpty)
    #expect(try a.item(storyID("starred"))?.contentHTML == "<p>body</p>", "detached but still starred → exempt")
    #expect(try ContentRetention.run(in: b.context, now: world.clock.now, storagePressure: true).demotedItemIDs.isEmpty)

    // Even under pressure the kept item survives as a listable reference on both devices.
    try ContentRetention.run(in: a.context, now: world.clock.now, storagePressure: true)
    try await world.syncAll(devices)
    for device in devices {
      let item = try #require(try device.item(storyID("starred")))
      #expect(item.retentionStatus == .referenceOnly)
      #expect(item.title == "Starred")
      #expect(item.feed == nil)
      #expect(try device.itemState(storyID("starred"))?.isStarred == true)
    }
  }
}
