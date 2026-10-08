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
    #expect(summary.foldersCreated == 3)
    #expect(summary.membershipsCreated == 3)
    #expect(summary.recoveredFromMalformedXML == false)

    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == [["Tech"], ["Tech", "Swift"], ["Empty Folder"]])

    let fireball = try #require(snapshot.entry("https://daringfireball.net/feeds/main"))
    #expect(fireball.folders.isEmpty)
    #expect(fireball.feed.title == "Daring Fireball")
    #expect(fireball.feed.customTitle == nil)
    #expect(fireball.feed.siteURL == "https://daringfireball.net/")

    #expect(snapshot.entry("https://www.theverge.com/rss/index.xml")?.folders == [["Tech"]])
    #expect(snapshot.entry("https://www.swift.org/atom.xml")?.folders == [["Tech", "Swift"]])
    #expect(snapshot.entry("https://www.swiftbysundell.com/rss")?.folders == [["Tech", "Swift"]])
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
    #expect(snapshot.entry("http://feeds.bbci.co.uk/news/rss.xml")?.folders == [["News"]])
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
    #expect(Set(feed.folders) == [["Apple"], ["Mac"]])
    #expect(feed.feed.title == "6to5")  // first occurrence wins
  }

  @Test
  func mergesIntoExistingLibraryWithoutOverwritingLocalEdits() async throws {
    let store = InMemoryOPMLLibraryStore(snapshot: OPMLLibrarySnapshot(
      feeds: [
        .init(
          feed: OPMLFeed(normalizedURL: "https://www.theverge.com/rss/index.xml", title: "The Verge", customTitle: "Verge"),
          folders: [["tech"]]
        ),
      ],
      folders: [["tech"]]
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
    #expect(snapshot.folders == [["tech"], ["Mobile"]])
    let verge = try #require(snapshot.entry("https://www.theverge.com/rss/index.xml"))
    #expect(verge.feed.customTitle == "Verge")
    #expect(verge.feed.title == "The Verge")
    #expect(verge.folders == [["tech"], ["Mobile"]])
    #expect(snapshot.entry("https://feeds.arstechnica.com/arstechnica/index")?.folders == [["tech"]])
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
    let store = FailingInsertStore(failingURLs: ["https://example.com/bad.xml"])
    let service = OPMLService(store: store)

    let summary = try await service.importOPML(opml("""
      <outline text="Bad" xmlUrl="https://example.com/bad.xml"/>
      <outline text="Good" xmlUrl="https://example.com/good.xml"/>
    """))

    #expect(summary.added == 1)
    #expect(summary.failed == 1)
    #expect(summary.failures.first?.reason == .storeError("boom"))
    #expect(summary.failures.first?.name == "Bad")
  }
}
