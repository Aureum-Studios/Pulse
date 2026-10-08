import Foundation
import Testing
@testable import OPMLService

struct OPMLImportTests {
  private let library = opml("""
      <outline type="rss" text="Daring Fireball" title="Daring Fireball" xmlUrl="https://daringfireball.net/feeds/main" htmlUrl="https://daringfireball.net/"/>
      <outline text="Tech" title="Tech">
        <outline type="rss" text="The Verge" xmlUrl="https://www.theverge.com/rss/index.xml" htmlUrl="https://www.theverge.com"/>
        <outline text="Swift">
          <outline type="rss" text="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
          <outline type="rss" text="Swift by Sundell" xmlUrl="https://www.swiftbysundell.com/rss"/>
        </outline>
      </outline>
      <outline text="Empty Folder"/>
  """)

  @Test
  func mapsNestedOutlinesToFeedsAndFolders() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(library)

    #expect(summary.added == 4)
    #expect(summary.skipped == 0)
    #expect(summary.failed == 0)
    #expect(summary.foldersCreated == 3)  // Tech, Swift, Empty Folder
    #expect(summary.membershipsCreated == 5)  // Verge→Tech; Swift.org and Sundell → Tech + Swift
    #expect(summary.recoveredFromMalformedXML == false)

    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == ["Tech", "Swift", "Empty Folder"])

    let fireball = try #require(snapshot.entry("https://daringfireball.net/feeds/main"))
    #expect(fireball.folders.isEmpty)
    #expect(fireball.feed.title == "Daring Fireball")
    #expect(fireball.feed.customTitle == nil)
    #expect(fireball.feed.siteURL == "https://daringfireball.net/")

    #expect(snapshot.entry("https://www.theverge.com/rss/index.xml")?.folders == ["Tech"])
    #expect(snapshot.entry("https://www.swift.org/atom.xml")?.folders == ["Tech", "Swift"])
    #expect(snapshot.entry("https://www.swiftbysundell.com/rss")?.folders == ["Tech", "Swift"])
    #expect(snapshot.entry("https://www.swift.org/atom.xml")?.feed.title == "Swift.org")
  }

  @Test
  func reimportIsIdempotent() async throws {
    let (service, store) = makeService()
    _ = try await service.importOPML(library)
    let afterFirst = await store.librarySnapshot()

    let second = try await service.importOPML(library)

    #expect(second.added == 0)
    #expect(second.skipped == 4)
    #expect(second.failed == 0)
    #expect(second.skippedEntries.allSatisfy { $0.reason == .alreadySubscribed })
    #expect(second.foldersCreated == 0)
    #expect(second.membershipsCreated == 0)
    #expect(await store.librarySnapshot() == afterFirst)

    let third = try await service.importOPML(library)
    #expect(third == second)
    #expect(await store.librarySnapshot() == afterFirst)
  }

  @Test
  func opml10WithoutHeadOrTitleAttributes() async throws {
    let data = Data("""
    <?xml version="1.0"?>
    <opml version="1.0">
      <body>
        <outline text="News">
          <outline text="BBC" type="rss" xmlUrl="http://feeds.bbci.co.uk/news/rss.xml"/>
        </outline>
        <outline text="NASA" type="rss" xmlUrl="https://www.nasa.gov/rss/dyn/breaking_news.rss"/>
      </body>
    </opml>
    """.utf8)
    let (service, store) = makeService()

    let summary = try await service.importOPML(data)

    #expect(summary.added == 2)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.entry("http://feeds.bbci.co.uk/news/rss.xml")?.feed.title == "BBC")
    #expect(snapshot.entry("http://feeds.bbci.co.uk/news/rss.xml")?.folders == ["News"])
    #expect(snapshot.entry("https://www.nasa.gov/rss/dyn/breaking_news.rss")?.folders == [])
  }

  @Test
  func duplicateFeedAcrossFoldersBecomesOneFeedInSeveralFolders() async throws {
    let data = opml("""
      <outline text="Apple">
        <outline text="6to5" xmlUrl="https://sixcolors.com/feed/"/>
      </outline>
      <outline text="Mac">
        <outline text="Six Colors" xmlUrl="https://SixColors.com/feed#top"/>
      </outline>
      <outline text="Six Colors" xmlUrl="https://sixcolors.com/feed"/>
    """)
    let (service, store) = makeService()

    let summary = try await service.importOPML(data)

    #expect(summary.added == 1)
    #expect(summary.skipped == 2)
    #expect(summary.skippedEntries.map(\.reason) == [.duplicateInFile, .duplicateInFile])
    #expect(summary.membershipsCreated == 2)

    let snapshot = await store.librarySnapshot()
    #expect(snapshot.feeds.count == 1)
    let feed = try #require(snapshot.entry("https://sixcolors.com/feed"))
    #expect(Set(feed.folders) == ["Apple", "Mac"])
    #expect(feed.feed.title == "6to5")  // first occurrence wins
  }

  @Test
  func mergesIntoExistingLibraryWithoutOverwritingLocalEdits() async throws {
    let store = InMemoryOPMLLibraryStore(snapshot: OPMLLibrarySnapshot(
      feeds: [
        .init(
          feed: OPMLFeed(normalizedURL: "https://www.theverge.com/rss/index.xml", title: "The Verge", customTitle: "Verge"),
          folders: ["tech"]
        ),
      ],
      folders: ["tech"]
    ))
    let (service, _) = makeService(store)

    let summary = try await service.importOPML(opml("""
      <outline text="  TECH ">
        <outline text="The Verge - All Posts" xmlUrl="HTTPS://WWW.THEVERGE.COM/rss/index.xml/"/>
        <outline text="Ars Technica" xmlUrl="https://feeds.arstechnica.com/arstechnica/index"/>
      </outline>
      <outline text="Mobile">
        <outline text="The Verge" xmlUrl="https://www.theverge.com/rss/index.xml"/>
      </outline>
    """))

    #expect(summary.added == 1)
    #expect(summary.skipped == 2)
    #expect(summary.skippedEntries.map(\.reason) == [.alreadySubscribed, .duplicateInFile])
    #expect(summary.foldersCreated == 1)  // "Mobile"; "  TECH " matched existing "tech"
    #expect(summary.membershipsCreated == 2)  // Ars→tech, Verge→Mobile

    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == ["tech", "Mobile"])
    let verge = try #require(snapshot.entry("https://www.theverge.com/rss/index.xml"))
    #expect(verge.feed.customTitle == "Verge")
    #expect(verge.feed.title == "The Verge")
    #expect(verge.folders == ["tech", "Mobile"])
    #expect(snapshot.entry("https://feeds.arstechnica.com/arstechnica/index")?.folders == ["tech"])
  }

  @Test
  func differingTextAndTitleImportAsCustomTitle() async throws {
    let (service, store) = makeService()

    _ = try await service.importOPML(opml("""
      <outline text="DF" title="Daring Fireball" xmlUrl="https://daringfireball.net/feeds/main"/>
      <outline text="Same" title="Same" xmlUrl="https://example.com/same.xml"/>
      <outline title="Only Title" xmlUrl="https://example.com/title.xml"/>
      <outline text="https://example.com/url-as-name.xml" xmlUrl="https://example.com/url-as-name.xml"/>
    """))

    let snapshot = await store.librarySnapshot()
    let fireball = try #require(snapshot.entry("https://daringfireball.net/feeds/main")?.feed)
    #expect(fireball.title == "Daring Fireball")
    #expect(fireball.customTitle == "DF")
    #expect(snapshot.entry("https://example.com/same.xml")?.feed.title == "Same")
    #expect(snapshot.entry("https://example.com/same.xml")?.feed.customTitle == nil)
    #expect(snapshot.entry("https://example.com/title.xml")?.feed.title == "Only Title")
    #expect(snapshot.entry("https://example.com/url-as-name.xml")?.feed.title == nil)
  }

  @Test
  func storeInsertErrorsCountAsFailedAndImportContinues() async throws {
    let store = FailingStore(failingInserts: ["https://example.com/bad.xml"])
    let service = OPMLService(store: store)

    let summary = try await service.importOPML(opml("""
      <outline text="Bad" xmlUrl="https://example.com/bad.xml"/>
      <outline text="Good" xmlUrl="https://example.com/good.xml"/>
    """))

    #expect(summary.added == 1)
    #expect(summary.failed == 1)
    #expect(summary.failures.first?.reason == .store(boom(.insertFeed)))
    #expect(boomError.underlyingType.hasSuffix("FailingStore.Boom"))
    #expect(summary.failures.first?.name == "Bad")
  }

  @Test
  func folderStoreErrorsBecomeTypedWarnings() async throws {
    let store = FailingStore(failingFolders: ["Broken"], failingLinks: ["https://example.com/unlinked.xml"])
    let service = OPMLService(store: store)

    let summary = try await service.importOPML(opml("""
      <outline text="Broken">
        <outline text="In broken" xmlUrl="https://example.com/in-broken.xml"/>
      </outline>
      <outline text="broken">
        <outline text="In broken again" xmlUrl="https://example.com/in-broken-2.xml"/>
      </outline>
      <outline text="Fine">
        <outline text="Unlinked" xmlUrl="https://example.com/unlinked.xml"/>
      </outline>
    """))

    #expect(summary.added == 3)
    #expect(summary.failed == 0)
    #expect(summary.warnings == [  // the failed folder is reported (and attempted) once
      .folderNotCreated(name: "Broken", error: boom(.ensureFolder)),
      .folderLinkFailed(normalizedURL: "https://example.com/unlinked.xml", folder: "Fine", error: boom(.linkFeed)),
    ])
    let snapshot = try await store.librarySnapshot()
    #expect(snapshot.entry("https://example.com/in-broken.xml")?.folders == [])
    #expect(snapshot.entry("https://example.com/unlinked.xml")?.folders == [])
  }

  @Test
  func typedFeedOutlineWithoutURLIsAMissingURLFailureNotAFolder() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml("""
      <outline text="News">
        <outline type="rss" text="No URL"/>
        <outline type="Atom" text="Site only" htmlUrl="https://site.example.com/"/>
        <outline text="Untyped site only" htmlUrl="https://other.example.com/"/>
        <outline text="Empty xmlUrl" xmlUrl=""/>
        <outline text="Real" xmlUrl="https://example.com/real.xml"/>
      </outline>
    """))

    #expect(summary.added == 1)
    #expect(summary.failed == 4)
    #expect(summary.failures.map(\.reason) == Array(repeating: .missingURL, count: 4))
    #expect(summary.failures.map(\.name) == ["No URL", "Site only", "Untyped site only", "Empty xmlUrl"])
    #expect(summary.failures.allSatisfy { $0.folders == ["News"] && $0.rawURL == nil })
    #expect(summary.foldersCreated == 1)
    #expect(await store.librarySnapshot().folders == ["News"])
  }

  @Test
  func everyAncestorBecomesAFlatFolderWithCaseInsensitiveNames() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml("""
      <outline text="Tech">
        <outline text="Swift">
          <outline text="tech">
            <outline text="Deep" xmlUrl="https://example.com/deep.xml"/>
          </outline>
        </outline>
        <outline text=" SWIFT ">
          <outline text="Other" xmlUrl="https://example.com/other.xml"/>
        </outline>
      </outline>
      <outline text="swift">
        <outline text="Deep again" xmlUrl="https://example.com/deep.xml"/>
      </outline>
    """))

    #expect(summary.added == 2)
    #expect(summary.skipped == 1)
    #expect(summary.foldersCreated == 2)  // "Tech" and "Swift"; "tech"/" SWIFT "/"swift" reuse them
    #expect(summary.membershipsCreated == 4)  // Deep→Tech,Swift; Other→Tech,Swift
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == ["Tech", "Swift"])
    #expect(snapshot.entry("https://example.com/deep.xml")?.folders == ["Tech", "Swift"])
    #expect(snapshot.entry("https://example.com/other.xml")?.folders == ["Tech", "Swift"])
  }

  @Test
  func reimportOfNestedFileMakesZeroWrites() async throws {
    let store = RecordingStore()
    let service = OPMLService(store: store)
    _ = try await service.importOPML(library)
    let writesAfterFirst = await store.writeCalls
    #expect(writesAfterFirst == 4 + 3 + 5)  // feeds + folders + memberships

    let second = try await service.importOPML(library)

    #expect(second.added == 0)
    #expect(await store.writeCalls == writesAfterFirst)
  }

  @Test
  func feedsGetAtMostMaxFolderDepthAncestorFolders() async throws {
    let depth = OPMLService.maxFolderDepth + 6
    let body = (0..<depth).map { "<outline text=\"L\($0)\">" }.joined()
      + #"<outline text="Deep" xmlUrl="https://example.com/deep.xml"/>"#
      + String(repeating: "</outline>", count: depth)
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml(body))

    let kept = (0..<OPMLService.maxFolderDepth).map { "L\($0)" }
    let skipped = (OPMLService.maxFolderDepth..<depth).map { "L\($0)" }
    #expect(summary.recoveredFromMalformedXML == false)
    #expect(summary.added == 1)
    #expect(summary.foldersCreated == OPMLService.maxFolderDepth)
    #expect(summary.membershipsCreated == OPMLService.maxFolderDepth)
    #expect(summary.warnings == skipped.map { .folderNestingTooDeep(skippedFolder: $0, maxDepth: OPMLService.maxFolderDepth) })
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == kept)
    #expect(snapshot.entry("https://example.com/deep.xml")?.folders == kept)
  }
}
