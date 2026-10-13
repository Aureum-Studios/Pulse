import Foundation
import SwiftData
import Testing
@testable import SyncStore

/// AUR-67 — same-named folders created on separate devices merge on sync: exactly one folder per
/// name, feed memberships unioned, nothing lost, and the merge is idempotent.
@MainActor
struct FolderNameMergeSyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"
  private let thirdFeedURL = "https://example.net/atom.xml"

  @Test(arguments: [["A", "B", "C"], ["C", "B", "A"], ["B", "A", "C"]])
  func sameNamedFoldersOnThreeDevices_mergeIntoOne_withMembershipsUnioned(syncOrder: [String]) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let byID = Dictionary(uniqueKeysWithValues: zip(["A", "B", "C"], devices))
    for (device, url) in zip(devices, [feedURL, otherFeedURL, thirdFeedURL]) {
      let news = try device.makeFolder("News")
      news.feeds.append(try device.subscribe(url))
      try device.context.save()
      try device.engine.captureLocalChanges()
      world.clock.advance()
    }

    try await world.syncAll(syncOrder.compactMap { byID[$0] }, rounds: 3)

    for device in devices {
      let folders = try device.folders()
      #expect(folders.map(\.name) == ["News"], "one folder per name")
      #expect(Set(try #require(folders.first).feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL, thirdFeedURL])
      #expect(try device.feeds().count == 3, "no feed lost")
    }
    let survivorIDs = Set(try devices.map { try #require(try $0.folders().first).id })
    #expect(survivorIDs.count == 1, "every device keeps the same folder")
    try world.expectConverged(devices)
  }

  @Test
  func mergeIsIdempotent_noDuplicates_andLaterRoundsPushNothing() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    for device in devices {
      let folder = try device.makeFolder("Tech")
      folder.feeds.append(try device.subscribe(feedURL))
      try device.context.save()
      world.clock.advance()
    }
    try await world.syncAll(devices)
    let before = try world.expectConverged(devices)

    for _ in 0..<3 {
      for device in devices {
        let report = try await device.sync()
        #expect(report.pushed == 0)
      }
    }
    for device in devices {
      let folders = try device.folders()
      #expect(folders.count == 1)
      #expect(try #require(folders.first).feeds.map(\.normalizedURL) == [feedURL], "membership not duplicated")
    }
    #expect(try world.librarySummary(devices[0]) == before)
  }

  @Test
  func differentNamesStaySeparate_andMergedFolderKeepsLaterEdits() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    let newsA = try a.makeFolder("News")
    newsA.feeds.append(try a.subscribe(feedURL))
    _ = try a.makeFolder("Blogs")
    try a.context.save()
    let newsB = try b.makeFolder("News")
    newsB.feeds.append(try b.subscribe(otherFeedURL))
    _ = try b.makeFolder("news")  // names match exactly, as OPML import does
    try b.context.save()
    try await world.syncAll(devices)

    for device in devices {
      #expect(try device.folders().map(\.name).sorted() == ["Blogs", "News", "news"])
    }

    // An edit to the surviving folder afterwards syncs normally.
    world.clock.advance()
    let survivor = try #require(try a.folders().first { $0.name == "News" })
    #expect(Set(survivor.feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL])
    survivor.feeds.removeAll { $0.normalizedURL == feedURL }
    try a.context.save()
    try a.engine.captureLocalChanges()
    try await world.syncAll(devices)
    let onB = try #require(try b.folders().first { $0.name == "News" })
    #expect(onB.feeds.map(\.normalizedURL) == [otherFeedURL])
    #expect(try b.feeds().count == 2, "unfiling never unsubscribes")
    try world.expectConverged(devices)
  }

  // MARK: - Survivor choice (B4)

  @Test(arguments: [["A", "B"], ["B", "A"]])
  func survivorIsTheSmallestFolderID_whicheverDeviceSyncsFirst(syncOrder: [String]) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let byID = Dictionary(uniqueKeysWithValues: zip(["A", "B"], devices))
    // The larger id is created first and on the device that may sync first.
    try makeFolder(id: "folder-z", "News", feed: feedURL, on: devices[0])
    world.clock.advance()
    try makeFolder(id: "folder-a", "News", feed: otherFeedURL, on: devices[1])

    try await world.syncAll(syncOrder.compactMap { byID[$0] }, rounds: 3)

    for device in devices {
      let folders = try device.folders()
      #expect(folders.map(\.id) == ["folder-a"], "smallest id survives")
      #expect(Set(try #require(folders.first).feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL])
    }
    let loser = try await world.cloud.records(of: .folder).compactMap { record -> FolderRecord? in
      guard case .folder(let folder) = record, folder.folderID == "folder-z" else { return nil }
      return folder
    }.first
    #expect(loser?.isDeleted.value == true)
    #expect(loser?.mergedInto.value == "folder-a", "forwarding tombstone points at the survivor")
    try world.expectConverged(devices)
  }

  // MARK: - Late edits to a merged-away folder (B1: probes P1, P2)

  /// B and C share folder-b; A then creates folder-a with the same name and merges folder-b away,
  /// while C (offline, hasn't seen the merge) keeps editing folder-b.
  private func lateEditWorld() async throws -> (SyncWorld, [SimulatedDevice]) {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C")
    let (a, b, c) = (devices[0], devices[1], devices[2])
    try makeFolder(id: "folder-b", "News", feed: feedURL, on: b)
    try await b.sync()
    try await c.sync()
    #expect(try c.folder(id: "folder-b") != nil)

    world.clock.advance()
    try makeFolder(id: "folder-a", "News", feed: otherFeedURL, on: a)
    try await a.sync()
    try await a.sync()
    #expect(try a.folders().map(\.id) == ["folder-a"], "A merged folder-b away")
    world.clock.advance()
    return (world, devices)
  }

  @Test
  func P1_feedFiledIntoMergedAwayFolderByAStaleDevice_landsInTheSurvivor() async throws {
    let (world, devices) = try await lateEditWorld()
    let c = devices[2]
    let stale = try #require(try c.folder(id: "folder-b"))
    stale.feeds.append(try c.subscribe(thirdFeedURL))
    try c.context.save()
    try c.engine.captureLocalChanges()

    try await world.syncAll(devices, rounds: 3)

    for device in devices {
      let folders = try device.folders()
      #expect(folders.map(\.id) == ["folder-a"])
      #expect(
        Set(try #require(folders.first).feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL, thirdFeedURL],
        "the late filing is not lost")
    }
    try world.expectConverged(devices)
    for device in devices { #expect(try await device.sync().pushed == 0) }
  }

  @Test
  func P2_renameOfMergedAwayFolderByAStaleDevice_renamesTheSurvivor() async throws {
    let (world, devices) = try await lateEditWorld()
    let c = devices[2]
    try #require(try c.folder(id: "folder-b")).name = "Reading"
    try c.context.save()
    try c.engine.captureLocalChanges()

    try await world.syncAll(devices, rounds: 3)

    for device in devices {
      let folders = try device.folders()
      #expect(folders.map(\.id) == ["folder-a"])
      #expect(folders.map(\.name) == ["Reading"], "the late rename is not lost")
      #expect(Set(try #require(folders.first).feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL])
    }
    try world.expectConverged(devices)
    for device in devices { #expect(try await device.sync().pushed == 0) }
  }

  // MARK: - Compatibility

  @Test
  func folderRecordWrittenBeforeAUR67_decodesAsNeverMerged() throws {
    // Today's encoding of a folder record, minus the field AUR-67 added.
    let current = SyncRecord.folder(
      FolderRecord(
        folderID: "f", isDeleted: .baseline(false),
        name: LWWRegister("News", stamp: SyncStamp(milliseconds: 1, deviceID: "A")), sortOrder: .baseline(0)))
    var json = try #require(
      try JSONSerialization.jsonObject(with: try SyncRecordCoding.encode(current)) as? [String: Any])
    var folder = try #require(json["folder"] as? [String: Any])
    var payload = try #require(folder["_0"] as? [String: Any])
    #expect(payload.removeValue(forKey: "mergedInto") != nil)
    folder["_0"] = payload
    json["folder"] = folder
    let legacy = try JSONSerialization.data(withJSONObject: json)
    guard case .folder(let record) = try SyncRecordCoding.decode(legacy) else {
      Issue.record("not a folder record")
      return
    }
    #expect(record.mergedInto.value == nil)
    #expect(record.mergedInto.stamp.isBaseline)
    #expect(record.name.value == "News")
  }

  // MARK: - Helpers

  private func makeFolder(id: String, _ name: String, feed url: String, on device: SimulatedDevice) throws {
    let folder = Folder(id: id, name: name)
    device.context.insert(folder)
    folder.feeds.append(try device.subscribe(url))
    try device.context.save()
    try device.engine.captureLocalChanges()
  }
}
