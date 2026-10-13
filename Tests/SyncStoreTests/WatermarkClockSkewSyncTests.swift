import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-68 B2 — a device with a fast clock must not lock items as read on other devices.
///
/// Each device owns its entry in the watermark record; a reader applies the max of entries no later
/// than its `MaxRegister.ceiling(now:)` (now + 5 min). A fast entry is ignored by healthy devices
/// but can't hide anyone else's entry, so outcomes don't depend on sync order. Nothing is capped
/// relative to a moving `now`, so there is no creep.
@MainActor
struct WatermarkClockSkewSyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let yearAhead: TimeInterval = 365 * 86400

  private func feedWatermarkInCloud(_ world: SyncWorld) async throws -> Date? {
    try await world.cloud.records(of: .feed).compactMap { record -> Date? in
      if case .feed(let feed) = record { return feed.markAllReadBefore.unfilteredValue }
      return nil
    }.first
  }

  /// A world where device "A" runs a year ahead and has just marked everything read (per feed and
  /// globally) and synced it.
  private func poisonedWorld(healthy ids: [String]) async throws -> (SyncWorld, SimulatedDevice, [SimulatedDevice]) {
    let world = SyncWorld()
    let a = try world.device("A", skew: yearAhead)
    let healthy = try ids.map { try world.device($0) }
    for device in [a] + healthy { try device.subscribe(feedURL) }
    try await world.syncAll([a] + healthy)
    let aNow = world.clock.now.addingTimeInterval(yearAhead)
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: aNow)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: a.context, to: aNow)
    try a.context.save()
    try await world.syncAll([a] + healthy)
    return (world, a, healthy)
  }

  // (1)
  @Test
  func yearAheadWatermark_overManyRounds_newItemsStayUnread_andExplicitUnreadWins() async throws {
    let (world, a, healthy) = try await poisonedWorld(healthy: ["B"])
    let b = healthy[0]
    #expect(try b.feed(feedURL)?.markAllReadBefore == nil)
    #expect(try b.settings()?.globalMarkAllReadBefore == nil)

    for round in 0..<5 {
      world.clock.advance(seconds: 3600)
      try await world.syncAll([a, b], rounds: 1)
      let id = "\(feedURL)|r\(round)"
      try b.insertFetchedItem(
        id, in: try #require(try b.feed(feedURL)), published: world.clock.now, firstSeenAt: world.clock.now)
      try b.context.save()
      try await b.sync()
      #expect(try b.unreadCount(feed: feedURL) == round + 1, "fresh item stays unread")
      try b.editState(id).markRead(true, at: world.clock.now)
      world.clock.advance()
      try b.editState(id).markRead(false, at: world.clock.now)
      try b.context.save()
      try await world.syncAll([b, a], rounds: 1)
    }
    #expect(try b.unreadCount(feed: feedURL) == 5)
    #expect(try b.unreadCount() == 5)
  }

  // (2)
  @Test
  func laterLegitimateMarkAllRead_reachesEveryDevice() async throws {
    let (world, a, healthy) = try await poisonedWorld(healthy: ["B", "C"])
    let (b, c) = (healthy[0], healthy[1])
    world.clock.advance(seconds: 3600)
    let legit = world.clock.now
    try #require(try b.feed(feedURL)).advanceMarkAllRead(to: legit)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: b.context, to: legit)
    try b.context.save()
    try await world.syncAll([a, b, c], rounds: 3)
    for device in [b, c] {
      #expect(try device.feed(feedURL)?.markAllReadBefore == ReadState.quantized(legit))
      #expect(try device.settings()?.globalMarkAllReadBefore == ReadState.quantized(legit))
    }
  }

  // (3)
  @Test
  func deviceJoiningAfterThePoison_isUnaffected() async throws {
    let (world, a, healthy) = try await poisonedWorld(healthy: ["B"])
    world.clock.advance(seconds: 3600)
    let c = try world.device("C")
    try await world.syncAll([a, healthy[0], c])
    #expect(try c.feed(feedURL)?.markAllReadBefore == nil)
    #expect(try c.settings()?.globalMarkAllReadBefore == nil)
    try c.insertFetchedItem(
      "\(feedURL)|new", in: try #require(try c.feed(feedURL)), published: world.clock.now, firstSeenAt: world.clock.now)
    try c.context.save()
    #expect(try c.unreadCount(feed: feedURL) == 1)
  }

  // (4)
  @Test
  func fixingTheFastClock_cleansTheCloud_andLaterRoundsPushNothing() async throws {
    let (world, a, healthy) = try await poisonedWorld(healthy: ["B"])
    let b = healthy[0]
    // While A's clock is wrong nothing ping-pongs: each device owns its own entry.
    world.clock.advance()
    for device in [a, b] { #expect(try await device.sync().pushed == 0) }

    a.setSkew(0)
    world.clock.advance()
    try await world.syncAll([a, b], rounds: 2)
    #expect(try await feedWatermarkInCloud(world) == nil)
    #expect(try a.feed(feedURL)?.markAllReadBefore == nil, "the bad local value was reset")
    #expect(try a.settings()?.globalMarkAllReadBefore == nil)
    world.clock.advance(seconds: 3600)
    for _ in 0..<3 { for device in [a, b] { #expect(try await device.sync().pushed == 0) } }
  }

  // (5)
  @Test
  func twoMinutesAhead_appliesExactly() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    for device in devices { try device.subscribe(feedURL) }
    try await world.syncAll(devices)
    let ahead = world.clock.now.addingTimeInterval(120)
    try #require(try devices[0].feed(feedURL)).advanceMarkAllRead(to: ahead)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: devices[0].context, to: ahead)
    try devices[0].context.save()
    try await world.syncAll(devices)
    for device in devices {
      #expect(try device.feed(feedURL)?.markAllReadBefore == ReadState.quantized(ahead))
      #expect(try device.settings()?.globalMarkAllReadBefore == ReadState.quantized(ahead))
    }
    #expect(MaxRegister.futureWatermarkTolerance == 5 * 60)
  }

  // (6)
  @Test
  func noChurnOnceSettled_evenAfterAnImplausibleLocalWrite() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    for device in devices { try device.subscribe(feedURL) }
    try await world.syncAll(devices)
    // A correct-clock device writing a far-future value: never leaves it, and is reset locally.
    try #require(try devices[0].feed(feedURL)).advanceMarkAllRead(to: world.clock.now.addingTimeInterval(yearAhead))
    try devices[0].context.save()
    try await world.syncAll(devices, rounds: 3)
    #expect(try devices[0].feed(feedURL)?.markAllReadBefore == nil)
    var pushed = 0
    for _ in 0..<4 {
      world.clock.advance(seconds: 600)
      for device in devices { pushed += try await device.sync().pushed }
    }
    #expect(pushed == 0)
  }

  // (B5) Order independence while the fast clock is still wrong.
  nonisolated static let orders: [[String]] = [
    ["A", "B", "C"], ["A", "C", "B"], ["B", "A", "C"], ["B", "C", "A"], ["C", "A", "B"], ["C", "B", "A"],
  ]

  @Test(arguments: orders)
  func legitimateMarkAllRead_reachesEveryDevice_inEverySyncOrder_whileAIsStillFast(order: [String]) async throws {
    let (world, a, healthy) = try await poisonedWorld(healthy: ["B", "C"])
    let devices = ["A": a, "B": healthy[0], "C": healthy[1]]
    world.clock.advance(seconds: 3600)
    let legit = ReadState.quantized(world.clock.now)
    let b = try #require(devices["B"])
    try #require(try b.feed(feedURL)).advanceMarkAllRead(to: legit)
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: b.context, to: legit)
    try b.context.save()

    // B pushes in its turn of round 0 and everyone after it fetches in round 0, everyone before
    // it in round 1: two rounds bound delivery for any order.
    for _ in 0..<2 {
      for id in order { try await #require(devices[id]).sync() }
    }
    for id in ["B", "C"] {
      let device = try #require(devices[id])
      #expect(try device.feed(feedURL)?.markAllReadBefore == legit, "\(id) has B's value (order \(order))")
      #expect(try device.settings()?.globalMarkAllReadBefore == legit, "\(id) has B's global value")
    }
    // A (still fast) keeps its own later value; its record carries B's entry.
    #expect(try a.feed(feedURL)?.markAllReadBefore ?? .distantPast > legit)
    // Settled: no device pushes anything more while A is still fast.
    for _ in 0..<2 { for id in order { #expect(try await #require(devices[id]).sync().pushed == 0) } }

    // After fixing A's clock, all three converge on B's value and stop pushing.
    a.setSkew(0)
    for _ in 0..<2 { for id in order { try await #require(devices[id]).sync() } }
    for device in devices.values {
      #expect(try device.feed(feedURL)?.markAllReadBefore == legit)
      #expect(try device.settings()?.globalMarkAllReadBefore == legit)
    }
    world.clock.advance()
    for _ in 0..<2 { for id in order { #expect(try await #require(devices[id]).sync().pushed == 0) } }
  }

  /// Residual, documented: an uncorrected fast entry starts counting once real time reaches it.
  @Test
  func uncorrectedFastEntry_countsOnceRealTimeReachesIt() async throws {
    let world = SyncWorld()
    let a = try world.device("A", skew: 3600)
    let b = try world.device("B")
    for device in [a, b] { try device.subscribe(feedURL) }
    try await world.syncAll([a, b])
    let aNow = world.clock.now.addingTimeInterval(3600)
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: aNow)
    try a.context.save()
    try await world.syncAll([a, b])
    #expect(try b.feed(feedURL)?.markAllReadBefore == nil)
    world.clock.advance(seconds: 3600)
    try await world.syncAll([a, b])
    #expect(try b.feed(feedURL)?.markAllReadBefore == ReadState.quantized(aNow))
  }

  /// B6: a stale copy of a device's entry pushed after a newer one never moves the cloud (or any
  /// device) backward — per-entry LWW by stamp.
  @Test
  func stalePushAfterANewerOne_neverRegressesTheCloudEntry() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    for device in devices { try device.subscribe(feedURL) }
    try await world.syncAll(devices)

    world.clock.advance()
    let first = ReadState.quantized(world.clock.now)
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: first)
    try a.context.save()
    try await a.sync()
    let stale = try #require(try await world.cloud.records(of: .feed).first)

    world.clock.advance()
    let second = ReadState.quantized(world.clock.now)
    try #require(try a.feed(feedURL)).advanceMarkAllRead(to: second)
    try a.context.save()
    try await a.sync()

    // A delayed retry delivers the older payload last.
    try await world.cloud.push([stale])
    guard case .feed(let cloudFeed) = try #require(try await world.cloud.records(of: .feed).first) else {
      Issue.record("expected a feed record"); return
    }
    #expect(cloudFeed.markAllReadBefore.entries["A"]?.value == second)
    try await world.syncAll(devices)
    #expect(try b.feed(feedURL)?.markAllReadBefore == second)
    #expect(try a.feed(feedURL)?.markAllReadBefore == second)
  }

  /// B8: a record written by a pre-release branch build (`"markAllReadBefore": {}`) in the cloud
  /// must not break sync rounds.
  @Test
  func syncRoundCompletes_withABranchEraEmptyWatermarkRecordInTheCloud() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    try devices[0].subscribe(feedURL)
    try await world.syncAll(devices)
    let record = try #require(try await world.cloud.records(of: .feed).first)
    var json = try #require(JSONSerialization.jsonObject(with: SyncRecordCoding.encode(record)) as? [String: Any])
    var wrapper = try #require(json["feed"] as? [String: Any])
    var inner = try #require(wrapper["_0"] as? [String: Any])
    inner["markAllReadBefore"] = [String: Any]()
    wrapper["_0"] = inner
    json["feed"] = wrapper
    await world.cloud.injectRaw(try JSONSerialization.data(withJSONObject: json), for: record.key)

    let c = try world.device("C")
    try await world.syncAll(devices + [c])
    #expect(try c.feed(feedURL) != nil)
    world.clock.advance()
    let markedAt = ReadState.quantized(world.clock.now)
    try #require(try c.feed(feedURL)).advanceMarkAllRead(to: markedAt)
    try c.context.save()
    try await world.syncAll(devices + [c])
    for device in devices + [c] { #expect(try device.feed(feedURL)?.markAllReadBefore == markedAt) }
  }
}
