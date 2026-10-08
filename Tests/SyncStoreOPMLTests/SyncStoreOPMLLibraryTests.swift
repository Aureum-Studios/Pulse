import Foundation
import OPMLService
import SwiftData
import SyncStore
import Testing
@testable import SyncStoreOPML

/// OPML through the SyncStore seam: OPMLService ↔ `SyncStoreOPMLLibrary` ↔ in-memory SwiftData.
@MainActor
struct SyncStoreOPMLLibraryTests {
  /// Keeps the container alive for the whole test alongside its context.
  @MainActor
  struct Fixture {
    let container: ModelContainer
    let context: ModelContext
    let library: SyncStoreOPMLLibrary
    var service: OPMLService { OPMLService(store: library) }

    init() throws {
      container = try SyncStoreSchema.makeModelContainer(inMemory: true)
      context = ModelContext(container)
      library = SyncStoreOPMLLibrary(context: context)
    }

    func folders() throws -> [Folder] {
      try context.fetch(FetchDescriptor<Folder>()).sorted { $0.sortOrder < $1.sortOrder }
    }

    func feeds() throws -> [Feed] {
      try context.fetch(FetchDescriptor<Feed>()).sorted { $0.normalizedURL < $1.normalizedURL }
    }

    func feed(_ url: String) throws -> Feed? {
      try feeds().first { $0.normalizedURL == url }
    }

    func folder(_ name: String) throws -> Folder? {
      try folders().first { $0.name == name }
    }
  }

  private static let fixedNow = Date(timeIntervalSince1970: 1_791_475_200)

  private static let nestedFile = Data("""
  <?xml version="1.0" encoding="UTF-8"?>
  <opml version="2.0">
    <head><title>Nested</title></head>
    <body>
      <outline text="DF" title="Daring Fireball" xmlUrl="https://daringfireball.net/feeds/main" htmlUrl="https://daringfireball.net/"/>
      <outline text="Tech">
        <outline text="The Verge" xmlUrl="https://www.theverge.com/rss/index.xml"/>
        <outline text="Swift">
          <outline text="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
        </outline>
      </outline>
      <outline text="Empty"/>
    </body>
  </opml>
  """.utf8)

  private static func urls(_ folder: Folder?) -> Set<String> {
    Set(folder?.feeds.map(\.normalizedURL) ?? [])
  }

  // MARK: - Import

  @Test
  func importPersistsFeedsAndNestedOutlinesAsFlatSyncStoreFolders() async throws {
    let fixture = try Fixture()

    let summary = try await fixture.service.importOPML(Self.nestedFile)

    #expect(summary.added == 3)
    #expect(summary.failed == 0)
    #expect(summary.foldersCreated == 3)
    #expect(summary.membershipsCreated == 3)  // Verge→Tech; Swift.org→Tech + Swift

    let folders = try fixture.folders()
    #expect(folders.map(\.name) == ["Tech", "Swift", "Empty"])
    #expect(folders.map(\.sortOrder) == [0, 1, 2])
    #expect(Self.urls(folders[0]) == ["https://www.theverge.com/rss/index.xml", "https://www.swift.org/atom.xml"])
    #expect(Self.urls(folders[1]) == ["https://www.swift.org/atom.xml"])
    #expect(folders[2].feeds.isEmpty)

    #expect(try fixture.feeds().count == 3)
    let fireball = try #require(try fixture.feed("https://daringfireball.net/feeds/main"))
    #expect(fireball.title == "Daring Fireball")
    #expect(fireball.customTitle == "DF")
    #expect(fireball.siteURL == "https://daringfireball.net/")
    #expect(fireball.format == .rss)
    #expect(fireball.health == .healthy)
  }

  @Test
  func newFoldersSortAfterExistingMaxAndNamesMatchCaseInsensitively() async throws {
    let fixture = try Fixture()
    fixture.context.insert(Folder(name: "Existing", sortOrder: 10))
    fixture.context.insert(Folder(name: "Other", sortOrder: 3))
    try fixture.context.save()

    let summary = try await fixture.service.importOPML(Data("""
    <opml version="2.0"><body>
      <outline text="  EXISTING ">
        <outline text="A" xmlUrl="https://a.example.com/feed"/>
      </outline>
      <outline text="New">
        <outline text="B" xmlUrl="https://b.example.com/feed"/>
      </outline>
    </body></opml>
    """.utf8))

    #expect(summary.foldersCreated == 1)
    let folders = try fixture.folders()
    #expect(folders.map(\.name) == ["Other", "Existing", "New"])
    #expect(folders.map(\.sortOrder) == [3, 10, 11])
    #expect(Self.urls(try fixture.folder("Existing")) == ["https://a.example.com/feed"])
    #expect(Self.urls(try fixture.folder("New")) == ["https://b.example.com/feed"])
  }

  @Test
  func reimportMakesZeroWrites() async throws {
    let fixture = try Fixture()
    _ = try await fixture.service.importOPML(Self.nestedFile)
    let savesAfterFirst = fixture.library.saveCount
    #expect(savesAfterFirst == 3 + 3 + 3)  // feeds + folders + memberships, one save each

    let second = try await fixture.service.importOPML(Self.nestedFile)

    #expect(second.added == 0)
    #expect(second.skipped == 3)
    #expect(second.foldersCreated == 0)
    #expect(second.membershipsCreated == 0)
    #expect(second.warnings.isEmpty)
    #expect(fixture.library.saveCount == savesAfterFirst)
    #expect(fixture.context.hasChanges == false)
    #expect(try fixture.feeds().count == 3)
    #expect(try fixture.folders().count == 3)
  }

  @Test
  func importDoesNotOverwriteLocalEdits() async throws {
    let fixture = try Fixture()
    let feed = Feed(normalizedURL: "https://www.swift.org/atom.xml", title: "Swift.org", customTitle: "Swift Blog")
    let folder = Folder(name: "tech", sortOrder: 0)
    folder.feeds.append(feed)
    fixture.context.insert(feed)
    fixture.context.insert(folder)
    try fixture.context.save()

    let summary = try await fixture.service.importOPML(Self.nestedFile)

    #expect(summary.added == 2)
    #expect(summary.skippedEntries.map(\.reason) == [.alreadySubscribed])
    let stored = try #require(try fixture.feed("https://www.swift.org/atom.xml"))
    #expect(stored.customTitle == "Swift Blog")
    #expect(try fixture.folders().map(\.name) == ["tech", "Swift", "Empty"])
    #expect(Self.urls(try fixture.folder("Swift")) == ["https://www.swift.org/atom.xml"])
  }

  // MARK: - Export

  @Test
  func exportsFlatOPMLFromTheSwiftDataStoreAndRoundTrips() async throws {
    let fixture = try Fixture()
    let alpha = Feed(normalizedURL: "https://a.example.com/feed", title: "A Feed", customTitle: "Alpha", siteURL: "https://a.example.com/")
    let bravo = Feed(normalizedURL: "https://b.example.com/feed", title: "Bravo")
    let charlie = Feed(normalizedURL: "https://c.example.com/feed", title: "Charlie")
    let tech = Folder(name: "Tech", sortOrder: 0)
    let fun = Folder(name: "Fun & Games", sortOrder: 1)
    let empty = Folder(name: "Empty", sortOrder: 2)
    tech.feeds.append(contentsOf: [bravo, alpha])
    fun.feeds.append(bravo)
    for model in [alpha, bravo, charlie] { fixture.context.insert(model) }
    for model in [tech, fun, empty] { fixture.context.insert(model) }
    try fixture.context.save()

    let data = try await fixture.service.exportOPML(now: Self.fixedNow)
    let xml = String(decoding: data, as: UTF8.self)

    #expect(xml.contains(#"<opml version="2.0">"#))
    let body = xml.components(separatedBy: "<body>\n")[1].components(separatedBy: "  </body>")[0]
    #expect(body == """
        <outline text="Tech" title="Tech">
          <outline type="rss" text="Alpha" title="A Feed" xmlUrl="https://a.example.com/feed" htmlUrl="https://a.example.com/"/>
          <outline type="rss" text="Bravo" title="Bravo" xmlUrl="https://b.example.com/feed"/>
        </outline>
        <outline text="Fun &amp; Games" title="Fun &amp; Games">
          <outline type="rss" text="Bravo" title="Bravo" xmlUrl="https://b.example.com/feed"/>
        </outline>
        <outline text="Empty" title="Empty"/>
        <outline type="rss" text="Charlie" title="Charlie" xmlUrl="https://c.example.com/feed"/>

    """)

    let copy = try Fixture()
    let summary = try await copy.service.importOPML(data)
    #expect(summary.added == 3)
    #expect(summary.failed == 0)
    let copied = try await copy.library.librarySnapshot()
    let original = try await fixture.library.librarySnapshot()
    #expect(copied == original)
    #expect(try copy.folders().map(\.name) == ["Tech", "Fun & Games", "Empty"])
    #expect(try copy.folders().map(\.sortOrder) == [0, 1, 2])
  }

  // MARK: - Seam contract

  @Test
  func linkingUnknownFeedOrFolderThrowsTypedErrors() async throws {
    let fixture = try Fixture()
    _ = try await fixture.library.insertFeedIfAbsent(OPMLFeed(normalizedURL: "https://a.example.com/feed"))

    do {
      _ = try await fixture.library.linkFeed(normalizedURL: "https://a.example.com/feed", toFolderNamed: "Nope")
      Issue.record("expected folderNotFound")
    } catch let error as SyncStoreOPMLLibrary.AdapterError {
      #expect(error == .folderNotFound(name: "Nope"))
    }
    do {
      _ = try await fixture.library.linkFeed(normalizedURL: "https://missing.example.com", toFolderNamed: "Nope")
      Issue.record("expected feedNotFound")
    } catch let error as SyncStoreOPMLLibrary.AdapterError {
      #expect(error == .feedNotFound(normalizedURL: "https://missing.example.com"))
    }
    let again = try await fixture.library.insertFeedIfAbsent(OPMLFeed(normalizedURL: "https://a.example.com/feed"))
    #expect(again == .alreadyExists)
  }
}
