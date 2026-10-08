import Foundation
import Testing
@testable import OPMLService

struct OPMLExportTests {
  private let fixedNow = Date(timeIntervalSince1970: 1_791_475_200)  // Thu, 08 Oct 2026 16:00:00 GMT

  private var richLibrary: OPMLLibrarySnapshot {
    OPMLLibrarySnapshot(
      feeds: [
        .init(feed: OPMLFeed(
          normalizedURL: "https://daringfireball.net/feeds/main",
          title: "Daring Fireball",
          customTitle: "DF",
          siteURL: "https://daringfireball.net/"
        )),
        .init(
          feed: OPMLFeed(normalizedURL: "https://www.swift.org/atom.xml", title: "Swift.org"),
          folders: ["Tech", "Swift"]
        ),
        .init(
          feed: OPMLFeed(
            normalizedURL: "https://example.com/feed?a=1&b=2",
            title: "Tom & Jerry's <Blog> \"quoted\"",
            siteURL: "https://example.com"
          ),
          folders: ["Tech", "Fun & Games"]
        ),
        .init(
          feed: OPMLFeed(normalizedURL: "https://sixcolors.com/feed", title: "Six Colors", customTitle: "6C"),
          folders: ["Tech"]
        ),
      ],
      folders: ["Tech", "Swift", "Fun & Games", "Empty"]
    )
  }

  @Test
  func exportsFlatOPML20WithFoldersCustomTitlesAndEscaping() async throws {
    let store = InMemoryOPMLLibraryStore(snapshot: richLibrary)
    let service = OPMLService(store: store)

    let xml = try await service.exportOPMLString(now: fixedNow)

    let expected = """
    <?xml version="1.0" encoding="UTF-8"?>
    <opml version="2.0">
      <head>
        <title>Pulse Subscriptions</title>
        <dateCreated>Thu, 08 Oct 2026 16:00:00 GMT</dateCreated>
        <docs>http://opml.org/spec2.opml</docs>
      </head>
      <body>
        <outline text="Tech" title="Tech">
          <outline type="rss" text="Swift.org" title="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
          <outline type="rss" text="Tom &amp; Jerry's &lt;Blog&gt; &quot;quoted&quot;" title="Tom &amp; Jerry's &lt;Blog&gt; &quot;quoted&quot;" xmlUrl="https://example.com/feed?a=1&amp;b=2" htmlUrl="https://example.com"/>
          <outline type="rss" text="6C" title="Six Colors" xmlUrl="https://sixcolors.com/feed"/>
        </outline>
        <outline text="Swift" title="Swift">
          <outline type="rss" text="Swift.org" title="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
        </outline>
        <outline text="Fun &amp; Games" title="Fun &amp; Games">
          <outline type="rss" text="Tom &amp; Jerry's &lt;Blog&gt; &quot;quoted&quot;" title="Tom &amp; Jerry's &lt;Blog&gt; &quot;quoted&quot;" xmlUrl="https://example.com/feed?a=1&amp;b=2" htmlUrl="https://example.com"/>
        </outline>
        <outline text="Empty" title="Empty"/>
        <outline type="rss" text="DF" title="Daring Fireball" xmlUrl="https://daringfireball.net/feeds/main" htmlUrl="https://daringfireball.net/"/>
      </body>
    </opml>

    """
    #expect(xml == expected)

    let data = try await service.exportOPML(now: fixedNow)
    #expect(data == Data(expected.utf8))
    let parsed = try OPMLDocument.parse(data)
    #expect(parsed.version == "2.0")
    #expect(parsed.title == "Pulse Subscriptions")
    #expect(parsed.recoveredFromMalformedXML == false)
  }

  @Test
  func exportThenImportRoundTripsToAnEquivalentLibrary() async throws {
    let source = InMemoryOPMLLibraryStore(snapshot: richLibrary)
    let exported = try await OPMLService(store: source).exportOPML(now: fixedNow)

    let destination = InMemoryOPMLLibraryStore()
    let summary = try await OPMLService(store: destination).importOPML(exported)

    #expect(summary.added == 4)
    #expect(summary.skipped == 2)  // two feeds are each repeated in a second folder
    #expect(summary.failed == 0)
    let original = LibraryView(await source.librarySnapshot())
    let roundTripped = LibraryView(await destination.librarySnapshot())
    #expect(roundTripped == original, "\n\(roundTripped)\n---\n\(original)")
  }

  @Test
  func nestedImportExportsFlatAndRoundTrips() async throws {
    let nested = opml("""
      <outline text="Tech">
        <outline text="Verge" xmlUrl="https://www.theverge.com/rss/index.xml"/>
        <outline text="Swift">
          <outline text="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
        </outline>
      </outline>
      <outline text="Empty"/>
    """)
    let first = InMemoryOPMLLibraryStore()
    _ = try await OPMLService(store: first).importOPML(nested)

    let xml = try await OPMLService(store: first).exportOPMLString(now: fixedNow)
    let body = xml.components(separatedBy: "<body>\n")[1].components(separatedBy: "  </body>")[0]
    #expect(body == """
        <outline text="Tech" title="Tech">
          <outline type="rss" text="Verge" title="Verge" xmlUrl="https://www.theverge.com/rss/index.xml"/>
          <outline type="rss" text="Swift.org" title="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
        </outline>
        <outline text="Swift" title="Swift">
          <outline type="rss" text="Swift.org" title="Swift.org" xmlUrl="https://www.swift.org/atom.xml"/>
        </outline>
        <outline text="Empty" title="Empty"/>

    """)

    let second = RecordingStore()
    _ = try await OPMLService(store: second).importOPML(Data(xml.utf8))
    #expect(LibraryView(try await second.librarySnapshot()) == LibraryView(await first.librarySnapshot()))

    // Our flat export re-imported into the library it came from: zero writes.
    let writes = await second.writeCalls
    _ = try await OPMLService(store: second).importOPML(Data(xml.utf8))
    _ = try await OPMLService(store: second).importOPML(nested)
    #expect(await second.writeCalls == writes)
  }

  @Test
  func importThenExportThenImportIsStable() async throws {
    let messy = opml("""
      <outline text="news">
        <outline text="BBC" xmlurl=" feed://feeds.bbci.co.uk/news/rss.xml "/>
        <outline text="Local" title="City Herald" xmlUrl="https://Herald.example.com:443/rss/" htmlUrl="/"/>
      </outline>
      <outline text="Caf&eacute;" xmlUrl="https://example.com/cafe.xml"/>
      <outline text="Folder only"/>
    """)
    let first = InMemoryOPMLLibraryStore()
    _ = try await OPMLService(store: first).importOPML(messy)
    let exported = try await OPMLService(store: first).exportOPML(now: fixedNow)

    let second = InMemoryOPMLLibraryStore()
    let summary = try await OPMLService(store: second).importOPML(exported)
    #expect(summary.added == 3)
    #expect(summary.failed == 0)
    #expect(LibraryView(await second.librarySnapshot()) == LibraryView(await first.librarySnapshot()))

    let herald = try #require(await second.librarySnapshot().entry("https://herald.example.com/rss"))
    #expect(herald.feed.title == "City Herald")
    #expect(herald.feed.customTitle == "Local")
    #expect(herald.feed.siteURL == "https://herald.example.com/")

    // Re-importing our own export into the library it came from changes nothing.
    let before = await first.librarySnapshot()
    let again = try await OPMLService(store: first).importOPML(exported)
    #expect(again.added == 0)
    #expect(again.failed == 0)
    #expect(await first.librarySnapshot() == before)
  }

  @Test
  func customTitleSurvivesRoundTripWhenFeedTitleIsNil() async throws {
    let source = InMemoryOPMLLibraryStore(snapshot: OPMLLibrarySnapshot(feeds: [
      .init(feed: OPMLFeed(normalizedURL: "https://x.example.com/feed", customTitle: "My Name")),
      .init(feed: OPMLFeed(normalizedURL: "https://y.example.com/feed")),
    ]))
    let xml = try await OPMLService(store: source).exportOPMLString(now: fixedNow)
    #expect(xml.contains(#"text="My Name" title="" xmlUrl="https://x.example.com/feed""#))
    #expect(xml.contains(#"text="https://y.example.com/feed" title="https://y.example.com/feed""#))

    let destination = InMemoryOPMLLibraryStore()
    _ = try await OPMLService(store: destination).importOPML(Data(xml.utf8))

    #expect(LibraryView(await destination.librarySnapshot()) == LibraryView(await source.librarySnapshot()))
    let renamed = try #require(await destination.librarySnapshot().entry("https://x.example.com/feed")?.feed)
    #expect(renamed.title == nil)
    #expect(renamed.customTitle == "My Name")
    #expect(await destination.librarySnapshot().entry("https://y.example.com/feed")?.feed.title == nil)
  }

  @Test
  func emptyLibraryExportsValidEmptyBody() async throws {
    let xml = try await OPMLService(store: InMemoryOPMLLibraryStore()).exportOPMLString(title: "Mine", now: fixedNow)
    #expect(xml.contains("<title>Mine</title>"))
    #expect(xml.contains("  <body>\n  </body>"))
    let parsed = try OPMLDocument.parse(Data(xml.utf8))
    #expect(parsed.outlines.isEmpty)
  }

  @Test
  func suggestedFilenameAndMetadata() {
    let name = OPMLService.suggestedExportFilename(now: fixedNow, timeZone: TimeZone(identifier: "America/New_York")!)
    #expect(name == "Pulse Subscriptions 2026-10-08.opml")
    #expect(OPMLService.fileExtension == "opml")
    #expect(OPMLService.mimeType == "text/x-opml")
  }
}
