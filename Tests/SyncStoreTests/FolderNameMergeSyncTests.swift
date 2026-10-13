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
}
