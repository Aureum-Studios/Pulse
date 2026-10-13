import Foundation
import OPMLService
import SwiftData
import Testing
@testable import SyncStore
@testable import SyncStoreOPML

/// AUR-27 — OPML through the SyncStore seam, driven by the fixture files in `Fixtures/OPML` (see
/// `OPMLFixtures`). `OPMLServiceTests` (AUR-25) cover parsing and classification edge cases with
/// inline snippets against the in-memory store, and `SyncStoreOPMLLibraryTests` cover the SwiftData
/// adapter; these run whole files through both stores, then through sync to other devices, and
/// back out as OPML.
@MainActor
struct OPMLFixtureSyncTests {
  private let fixedNow = Date(timeIntervalSince1970: 1_791_475_200)  // Thu, 08 Oct 2026 16:00:00 GMT
  private let arsURL = "https://feeds.arstechnica.com/arstechnica/index"

  private func expect(
    _ summary: OPMLImportSummary, matches expected: OPMLFixture.Expected,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(summary.added == expected.added, sourceLocation: sourceLocation)
    #expect(summary.skipped == expected.skipped, sourceLocation: sourceLocation)
    #expect(summary.failed == expected.failed, sourceLocation: sourceLocation)
    #expect(summary.total == expected.added + expected.skipped + expected.failed, sourceLocation: sourceLocation)
    #expect(summary.foldersCreated == expected.foldersCreated, sourceLocation: sourceLocation)
    #expect(summary.membershipsCreated == expected.membershipsCreated, sourceLocation: sourceLocation)
    #expect(summary.recoveredFromMalformedXML == expected.recoveredFromMalformedXML, sourceLocation: sourceLocation)
  }

  private func expect(
    _ view: OPMLLibraryView, matches expected: OPMLFixture.Expected,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(view.membership == expected.feeds, "\(view)", sourceLocation: sourceLocation)
    #expect(Set(view.folders) == expected.folders, sourceLocation: sourceLocation)
  }

  // MARK: - Import counts (in-memory seam store and SwiftData agree)

  @Test(arguments: OPMLFixture.all)
  func fixtureImportsWithManifestCounts_inMemoryAndIntoSwiftData(_ fixture: OPMLFixture) async throws {
    let data = try fixture.data()
    let memory = InMemoryOPMLLibraryStore()
    let world = SyncWorld()
    let device = try world.device("A")

    guard let expected = fixture.expected else {
      let error = try #require(fixture.error)
      await #expect(throws: error) { try await OPMLService(store: memory).importOPML(data) }
      await #expect(throws: error) { try await device.opmlService().importOPML(data) }
      #expect(await memory.librarySnapshot() == OPMLLibrarySnapshot())
      #expect(try device.feeds().isEmpty && device.folders().isEmpty)
      return
    }

    let inMemory = try await OPMLService(store: memory).importOPML(data)
    let intoSwiftData = try await device.opmlService().importOPML(data)

    expect(inMemory, matches: expected)
    #expect(intoSwiftData == inMemory, "the SwiftData adapter reports exactly what the seam store does")
    expect(OPMLLibraryView(await memory.librarySnapshot()), matches: expected)
    #expect(try await device.opmlView() == OPMLLibraryView(await memory.librarySnapshot()))
  }

  // MARK: - Round trip across devices

  @Test(arguments: OPMLFixture.importable)
  func importSyncExportImport_roundTripsToAnEquivalentLibrary_andEveryReimportIsANoOp(
    _ fixture: OPMLFixture
  ) async throws {
    let expected = try #require(fixture.expected)
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])

    let imported = try await a.opmlService().importOPML(try fixture.data())
    expect(imported, matches: expected)
    try await world.syncAll(devices)
    expect(try await b.opmlView(), matches: expected)
    #expect(try await b.opmlView() == a.opmlView(), "folders map flat the same way on every device")

    // B exports; a device on another Apple ID (never synced) imports that file.
    let exported = try await b.opmlService().exportOPML(now: fixedNow)
    let other = try SyncWorld().device("OTHER")
    let reimported = try await other.opmlService().importOPML(exported)
    #expect(reimported.added == expected.feeds.count)
    #expect(reimported.failed == 0)
    #expect(reimported.recoveredFromMalformedXML == false, "our own export is always well-formed")
    #expect(try await other.opmlView() == a.opmlView())
    #expect(try await other.opmlService().exportOPML(now: fixedNow) == exported, "export is stable")

    // Re-importing the export, or the original file, writes nothing and so syncs nothing.
    for (device, file) in [(b, exported), (a, try fixture.data())] {
      let library = device.opmlLibrary()
      let again = try await OPMLService(store: library).importOPML(file)
      #expect(again.added == 0)
      #expect(again.foldersCreated == 0)
      #expect(again.membershipsCreated == 0)
      #expect(library.saveCount == 0, "idempotent: zero store writes")
      #expect(try await device.sync().pushed == 0)
    }
    try world.expectConverged(devices)
  }

  // MARK: - Malformed files on top of a synced library

  @Test(arguments: OPMLFixture.malformed)
  func malformedFileImportedIntoASyncedLibrary_keepsLocalEdits_andSyncsOnlyWhatWasRecovered(
    _ fixture: OPMLFixture
  ) async throws {
    let expected = try #require(fixture.expected)
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    // The user already follows Ars, renamed it and filed it in "Reading", on another device.
    let ars = try b.subscribe(arsURL, title: "Ars Technica")
    ars.customTitle = "My Ars"
    let reading = try b.makeFolder("Reading")
    reading.feeds.append(ars)
    try b.context.save()
    try await world.syncAll(devices)

    world.clock.advance()
    let summary = try await a.opmlService().importOPML(try fixture.data())
    #expect(summary.recoveredFromMalformedXML)
    #expect(summary.added == expected.added - 1, "Ars was already subscribed")
    #expect(summary.skippedEntries.contains { $0.normalizedURL == arsURL && $0.reason == .alreadySubscribed })
    #expect(summary.failed == expected.failed)
    try a.engine.captureLocalChanges()
    try await world.syncAll(devices)

    for device in devices {
      let arsOnDevice = try #require(try device.feed(arsURL))
      #expect(arsOnDevice.customTitle == "My Ars", "import never overwrites a local edit")
      #expect(arsOnDevice.title == "Ars Technica")
      #expect(Set(arsOnDevice.folders.map(\.name)) == expected.feeds[arsURL, default: []].union(["Reading"]))
      #expect(try device.feeds().count == expected.feeds.count)
    }
    try world.expectConverged(devices)

    let again = try await a.opmlService().importOPML(try fixture.data())
    #expect(again.added == 0 && again.foldersCreated == 0 && again.membershipsCreated == 0)
    #expect(try await a.sync().pushed == 0)
  }

  @Test
  func nonOPMLFileThrows_andTheSyncedLibraryIsUntouched() async throws {
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    let (a, b) = (devices[0], devices[1])
    _ = try await a.opmlService().importOPML(try OPMLFixture.libraryNested.data())
    try await world.syncAll(devices)
    let before = try world.expectConverged(devices)

    let library = a.opmlLibrary()
    await #expect(throws: OPMLError.notOPML) {
      try await OPMLService(store: library).importOPML(try OPMLFixture.notOPML.data())
    }
    #expect(library.saveCount == 0)
    #expect(try await a.sync().pushed == 0)
    try await b.sync()
    #expect(try world.librarySummary(a) == before)
    #expect(try world.librarySummary(b) == before)
  }

  // MARK: - Same file imported on two devices before they first sync

  /// Feeds are keyed by normalized URL, so they merge. Folders are keyed by a per-device UUID, so the
  /// same folder names are created offline as separate folders; sync then merges them by name
  /// (AUR-67: one folder per name, memberships unioned, nothing lost).
  @Test
  func sameFileImportedOnTwoDevicesBeforeFirstSync_feedsAndFoldersMerge() async throws {
    let fixture = OPMLFixture.libraryNested
    let expected = try #require(fixture.expected)
    let world = SyncWorld()
    let devices = try world.devices("A", "B")
    for device in devices {
      _ = try await device.opmlService().importOPML(try fixture.data())
      world.clock.advance()
    }
    try await world.syncAll(devices)
    try world.expectConverged(devices)

    for device in devices {
      #expect(try device.feeds().count == expected.feeds.count, "one subscription per feed URL")
      for (url, folderNames) in expected.feeds {
        #expect(Set(try #require(try device.feed(url)).folders.map(\.name)) == folderNames)
      }
    }
    #expect(try await world.cloud.records(of: .feed).count == expected.feeds.count)

    for device in devices {
      let folderNames = try device.folders().map(\.name)
      #expect(folderNames.count == expected.folders.count, "one folder per name")
      #expect(Set(folderNames) == expected.folders)
      expect(try await device.opmlView(), matches: expected)
    }
    let liveFolders = try await world.cloud.records(of: .folder).filter {
      if case .folder(let folder) = $0 { return !folder.isDeleted.value }
      return false
    }
    #expect(liveFolders.count == expected.folders.count, "the duplicates are tombstoned in the cloud")
    // Idempotent: further rounds change nothing.
    for device in devices {
      #expect(try await device.sync().pushed == 0)
    }
    try world.expectConverged(devices)
    // An export from such a library still re-imports into one folder per name.
    let exported = try await devices[0].opmlService().exportOPML(now: fixedNow)
    let other = try SyncWorld().device("OTHER")
    _ = try await other.opmlService().importOPML(exported)
    expect(try await other.opmlView(), matches: expected)
  }
}
