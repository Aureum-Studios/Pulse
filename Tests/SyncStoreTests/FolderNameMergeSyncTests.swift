import Foundation
import SwiftData
import Testing
import OPMLService
@testable import SyncStore

/// AUR-67 — same-named folders created on separate devices merge on sync: exactly one folder per
/// name, feed memberships unioned, nothing lost, and the merge is idempotent.
@MainActor
struct FolderNameMergeSyncTests {
  private let feedURL = "https://example.com/feed.xml"
  private let otherFeedURL = "https://example.org/rss"
  private let thirdFeedURL = "https://example.net/atom.xml"
  private let fourthFeedURL = "https://example.dev/feed"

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
  func caseAndSpacingVariantsMerge_survivorKeepsItsSpelling_andLaterEditsSync() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    try makeFolder(id: "folder-a", "News", feed: feedURL, on: a)
    _ = try a.makeFolder("Blogs")
    try makeFolder(id: "folder-b", "news", feed: otherFeedURL, on: b)
    try makeFolder(id: "folder-c", "  NEWS\u{00A0} ", feed: thirdFeedURL, on: b)
    try await world.syncAll(devices, rounds: 3)

    for device in devices {
      #expect(try device.folders().map(\.name).sorted() == ["Blogs", "News"])
      let news = try #require(try device.folder(id: "folder-a"))
      #expect(Set(news.feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL, thirdFeedURL])
    }

    // An edit to the surviving folder afterwards syncs normally.
    world.clock.advance()
    let survivor = try #require(try a.folder(id: "folder-a"))
    survivor.feeds.removeAll { $0.normalizedURL == feedURL }
    try a.context.save()
    try a.engine.captureLocalChanges()
    try await world.syncAll(devices)
    let onB = try #require(try b.folder(id: "folder-a"))
    #expect(Set(onB.feeds.map(\.normalizedURL)) == [otherFeedURL, thirdFeedURL])
    #expect(try b.feeds().count == 3, "unfiling never unsubscribes")
    try world.expectConverged(devices)
  }

  @Test(arguments: ["Tech News", "tech news", "TECH NEWS", "  Tech   News ", "Tech\tNews", "tech\u{00A0}news"])
  func nameVariantsMatchTheSameFolder(_ variant: String) async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    try makeFolder(id: "folder-a", "Tech News", feed: feedURL, on: devices[0])
    try makeFolder(id: "folder-b", variant, feed: otherFeedURL, on: devices[1])
    try await world.syncAll(devices)
    for device in devices {
      #expect(try device.folders().map(\.id) == ["folder-a"])
      #expect(try device.folders().map(\.name) == ["Tech News"])
    }
    try world.expectConverged(devices)
  }

  @Test(arguments: ["Tech News", "tech news", "  Tech   News ", "Tech\u{00A0}News\u{200B}", "\u{FEFF}TECH\nnews", "Café", "Other"])
  func folderNameKeyMatchesOPMLImport(_ name: String) {
    #expect(FolderNameKey.key(name) == OPMLFolderName.key(name))
  }

  // MARK: - Rename into a taken name (B3)

  @Test
  func renamingIntoAnExistingName_mergesOnTheNextSync_evenOnASingleDevice() async throws {
    let world = SyncWorld()
    let a = try world.device("A")
    try makeFolder(id: "folder-a", "News", feed: feedURL, on: a)
    try makeFolder(id: "folder-b", "Reading", feed: otherFeedURL, on: a)
    try await a.sync()
    #expect(try a.folders().count == 2)

    world.clock.advance()
    try #require(try a.folder(id: "folder-b")).name = "news "
    try a.context.save()
    try await a.sync()

    let folders = try a.folders()
    #expect(folders.map(\.id) == ["folder-a"])
    #expect(folders.map(\.name) == ["News"], "the survivor keeps its name")
    #expect(Set(try #require(folders.first).feeds.map(\.normalizedURL)) == [feedURL, otherFeedURL])
    #expect(try await a.sync().pushed == 0, "idempotent")

    // A device joining later sees the merged library.
    let b = try world.device("B")
    try await world.syncAll([a, b])
    try world.expectConverged([a, b])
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

  /// Review r2 N1 (probe P6): a forwarded late rename must not beat a newer rename of the survivor,
  /// including on a device that joins afterwards and replays every record.
  @Test
  func forwardedLateRename_neverBeatsANewerSurvivorRename_evenForAJoiningDevice() async throws {
    let (world, devices) = try await lateEditWorld()
    let (a, c) = (devices[0], devices[2])
    try #require(try c.folder(id: "folder-b")).name = "Reading"
    try c.context.save()
    try c.engine.captureLocalChanges()
    try await world.syncAll(devices, rounds: 3)
    for device in devices { #expect(try device.folders().map(\.name) == ["Reading"]) }

    world.clock.advance()
    try #require(try a.folder(id: "folder-a")).name = "Daily"
    try a.context.save()
    try a.engine.captureLocalChanges()
    try await world.syncAll(devices, rounds: 3)
    for device in devices { #expect(try device.folders().map(\.name) == ["Daily"], "before join") }

    let e = try world.device("E")
    let everyone = devices + [e]
    try await world.syncAll(everyone, rounds: 3)
    for device in everyone {
      #expect(try device.folders().map(\.id) == ["folder-a"])
      #expect(try device.folders().map(\.name) == ["Daily"], "after join")
    }
    try world.expectConverged(everyone)
    for device in everyone { #expect(try await device.sync().pushed == 0) }
  }

  /// Review r2 N2: folder-c merges into folder-b, which merges into folder-a; a device that only
  /// ever saw folder-c files a feed into it and renames it. Everything lands on folder-a (two hops).
  @Test
  func lateEditsToADoublyMergedAwayFolder_followTheChainToTheFinalSurvivor() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B", "C", "D")
    let (a, b, c, d) = (devices[0], devices[1], devices[2], devices[3])
    try makeFolder(id: "folder-c", "News", feed: feedURL, on: c)
    try await c.sync()
    try await d.sync()
    world.clock.advance()
    try makeFolder(id: "folder-b", "News", feed: otherFeedURL, on: b)
    try await b.sync()
    try await b.sync()
    #expect(try b.folders().map(\.id) == ["folder-b"], "c merged into b")
    world.clock.advance()
    try makeFolder(id: "folder-a", "News", feed: thirdFeedURL, on: a)
    try await a.sync()
    try await a.sync()
    #expect(try a.folders().map(\.id) == ["folder-a"], "b merged into a")

    world.clock.advance()
    let stale = try #require(try d.folder(id: "folder-c"))
    stale.feeds.append(try d.subscribe(fourthFeedURL))
    stale.name = "Reading"
    try d.context.save()
    try d.engine.captureLocalChanges()
    try await world.syncAll(devices, rounds: 4)

    for device in devices {
      let folders = try device.folders()
      #expect(folders.map(\.id) == ["folder-a"])
      #expect(folders.map(\.name) == ["Reading"], "late rename reaches the final survivor")
      #expect(
        Set(try #require(folders.first).feeds.map(\.normalizedURL))
          == [feedURL, otherFeedURL, thirdFeedURL, fourthFeedURL], "late filing reaches the final survivor")
    }
    try world.expectConverged(devices)
    for device in devices { #expect(try await device.sync().pushed == 0) }
  }

  @Test
  func forwardingChain_followsEveryHop_andStopsAtACycle() {
    #expect(FolderForwarding.chain(from: "c", forwards: ["c": "b", "b": "a"]) == ["b", "a"])
    #expect(FolderForwarding.chain(from: "a", forwards: ["c": "b", "b": "a"]) == [])
    #expect(FolderForwarding.chain(from: "x", forwards: ["x": "y", "y": "z", "z": "x"]) == ["y", "z"])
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
