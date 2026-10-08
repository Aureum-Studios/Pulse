import Foundation
import Testing
@testable import OPMLService

struct OPMLMalformedInputTests {
  @Test
  func attributeNameCasingAndTypeVariants() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml("""
      <outline text="A" xmlUrl="https://a.example.com/feed"/>
      <outline text="B" xmlurl="https://b.example.com/feed" type="RSS"/>
      <outline text="C" XMLURL="https://c.example.com/feed" TYPE="atom"/>
      <outline TEXT="D" url="https://d.example.com/feed"/>
      <OUTLINE text="E" XmlUrl="https://e.example.com/feed" HTMLURL="https://e.example.com/"/>
    """))

    #expect(summary.added == 5)
    #expect(summary.failed == 0)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.feeds.map(\.feed.title) == ["A", "B", "C", "D", "E"])
    #expect(snapshot.entry("https://e.example.com/feed")?.feed.siteURL == "https://e.example.com/")
  }

  @Test
  func missingVersionTitleTextAndHead() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(Data("""
    <opml><body>
      <outline xmlUrl="https://example.com/untitled.xml"/>
      <outline><outline text="Nameless parent child" xmlUrl="https://example.com/child.xml"/></outline>
    </body></opml>
    """.utf8))

    #expect(summary.added == 2)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.entry("https://example.com/untitled.xml")?.feed.title == nil)
    // A folder with no name is transparent: its children land in the parent.
    #expect(snapshot.folders.isEmpty)
    #expect(snapshot.entry("https://example.com/child.xml")?.folders == [])
  }

  @Test
  func htmlEntitiesAndBareAmpersands() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml("""
      <outline text="Caf&eacute; &mdash; News&nbsp;Desk" xmlUrl="https://example.com/cafe.xml"/>
      <outline text="AT&amp;amp;T &#8220;Blog&#8221;" xmlUrl="https://example.com/att.xml"/>
      <outline text="Q&A" xmlUrl="https://example.com/feed?a=1&b=2"/>
      <outline text="Esc" xmlUrl="https://example.com/feed?x=1&amp;amp;y=2"/>
      <outline text="Unknown &bogus; entity" xmlUrl="https://example.com/bogus.xml"/>
    """))

    #expect(summary.added == 5)
    #expect(summary.failed == 0)
    #expect(summary.recoveredFromMalformedXML == false)
    let titles = await store.librarySnapshot().feeds.map(\.feed.title)
    #expect(titles == ["Café — News Desk", "AT&T “Blog”", "Q&A", "Esc", "Unknown &bogus; entity"])
    let urls = await store.librarySnapshot().feeds.map(\.feed.normalizedURL)
    #expect(urls.contains("https://example.com/feed?a=1&b=2"))
    #expect(urls.contains("https://example.com/feed?x=1&y=2"))
  }

  @Test
  func bomLeadingWhitespaceAndJunk() async throws {
    let body = """
    \n\n   junk before the prolog
    <?xml version="1.0" encoding="UTF-8"?>
    <opml version="2.0"><body><outline text="Ünïcødé" xmlUrl="https://example.com/u.xml"/></body></opml>
    trailing junk <not closed
    """
    let utf8BOM = Data([0xEF, 0xBB, 0xBF]) + Data(body.utf8)
    var utf16 = Data([0xFF, 0xFE])
    utf16.append(body.replacingOccurrences(of: "UTF-8", with: "UTF-16").data(using: .utf16LittleEndian)!)

    for data in [utf8BOM, utf16] {
      let (service, store) = makeService()
      let summary = try await service.importOPML(data)
      #expect(summary.added == 1)
      #expect(summary.recoveredFromMalformedXML == false)
      #expect(await store.librarySnapshot().feeds.first?.feed.title == "Ünïcødé")
    }
  }

  @Test
  func latin1DeclaredEncoding() async throws {
    let xml = """
    <?xml version="1.0" encoding="ISO-8859-1"?>
    <opml version="1.1"><body><outline text="Caf\u{E9}" xmlUrl="https://example.com/c.xml"/></body></opml>
    """
    let data = try #require(xml.data(using: .isoLatin1))
    let (service, store) = makeService()

    let summary = try await service.importOPML(data)

    #expect(summary.added == 1)
    #expect(await store.librarySnapshot().feeds.first?.feed.title == "Café")
  }

  @Test
  func truncatedDocumentKeepsEverythingBeforeTheBreak() async throws {
    let data = Data("""
    <?xml version="1.0"?>
    <opml version="2.0"><head><title>Cut</title></head><body>
      <outline text="Folder">
        <outline text="One" xmlUrl="https://example.com/1.xml"/>
        <outline text="Two" xmlUrl="https://example.com/2.xml"/>
        <outline text="Three" xmlUrl="https://exam
    """.utf8)
    // Cut mid-attribute: "Three" must not be imported as a feed at "https://exam".
    let (service, store) = makeService()

    let summary = try await service.importOPML(data)

    #expect(summary.recoveredFromMalformedXML)
    #expect(summary.added == 2)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == [["Folder"]])
    #expect(snapshot.feeds.allSatisfy { $0.folders == [["Folder"]] })
  }

  @Test
  func unclosedHTMLStyleOutlinesStillImport() async throws {
    // Feed outlines never closed: the parser nests them, but feeds don't become folders.
    let data = Data("""
    <opml version="2.0"><body>
      <outline text="News">
        <outline text="A" xmlUrl="https://example.com/a.xml">
        <outline text="B" xmlUrl="https://example.com/b.xml">
      </outline>
    </body></opml>
    """.utf8)
    let (service, store) = makeService()

    let summary = try await service.importOPML(data)

    #expect(summary.added == 2)
    #expect(summary.recoveredFromMalformedXML)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == [["News"]])
    #expect(snapshot.entry("https://example.com/b.xml")?.folders == [["News"]])
  }

  @Test
  func relativeWhitespaceAndSchemeVariants() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(
      opml("""
        <outline text="ws" xmlUrl="   https://example.com/ws.xml &#10; "/>
        <outline text="space" xmlUrl="https://example.com/my feed.xml"/>
        <outline text="feed scheme" xmlUrl="feed://example.org/feed.xml"/>
        <outline text="feed wrap" xmlUrl="FEED:https://example.net/atom"/>
        <outline text="protocol relative" xmlUrl="//cdn.example.com/rss"/>
        <outline text="bare host" xmlUrl="blog.example.io/rss"/>
        <outline text="relative to htmlUrl" xmlUrl="/feeds/all.atom" htmlUrl="https://site.example.com/blog/"/>
        <outline text="relative to base" xmlUrl="sub/feed.xml"/>
      """),
      baseURL: URL(string: "https://files.example.com/exports/subs.opml")
    )

    #expect(summary.failed == 0)
    #expect(summary.added == 8)
    let urls = await store.librarySnapshot().feeds.map(\.feed.normalizedURL)
    #expect(urls == [
      "https://example.com/ws.xml",
      "https://example.com/my%20feed.xml",
      "http://example.org/feed.xml",
      "https://example.net/atom",
      "https://cdn.example.com/rss",
      "https://blog.example.io/rss",
      "https://site.example.com/feeds/all.atom",
      "https://files.example.com/exports/sub/feed.xml",
    ])
  }

  @Test
  func unusableEntriesAreFailedOrSkippedWithReasons() async throws {
    let (service, store) = makeService()

    let summary = try await service.importOPML(opml("""
      <outline text="Good" xmlUrl="https://example.com/good.xml"/>
      <outline text="Empty" xmlUrl="   "/>
      <outline text="Mail" xmlUrl="mailto:someone@example.com"/>
      <outline text="JS" xmlUrl="javascript:alert(1)"/>
      <outline text="FTP" xmlUrl="ftp://example.com/feed.xml"/>
      <outline text="No host" xmlUrl="http://"/>
      <outline text="Relative, no base" xmlUrl="/feed.xml"/>
      <outline text="Homepage" type="link" url="https://example.com/"/>
      <outline text="Include" type="include" url="https://example.com/other.opml"/>
    """))

    #expect(summary.added == 1)
    #expect(summary.skipped == 2)
    #expect(summary.failed == 6)
    #expect(summary.total == 9)
    #expect(summary.skippedEntries.map(\.reason) == [.notAFeed, .notAFeed])
    #expect(summary.failures.map(\.reason) == [
      .missingURL,
      .unsupportedScheme("mailto"),
      .unsupportedScheme("javascript"),
      .unsupportedScheme("ftp"),
      .invalidURL,
      .invalidURL,
    ])
    #expect(summary.failures.map(\.name) == ["Empty", "Mail", "JS", "FTP", "No host", "Relative, no base"])
    #expect(await store.librarySnapshot().feeds.count == 1)
  }

  @Test
  func messyRealWorldFileHasAccurateCountsAndIsIdempotent() async throws {
    var data = Data([0xEF, 0xBB, 0xBF])
    data.append(Data("""

      <?xml version="1.0" encoding="utf-8"?>
      <!DOCTYPE opml>
      <opml>
        <head><title>Exported &amp; edited</title></head>
        <body>
          <outline text="Tech &amp; Science" title="Tech &amp; Science">
            <outline type="rss" text="Ars" xmlUrl="https://feeds.arstechnica.com/arstechnica/index/"/>
            <outline type="RSS" text="Verge" xmlurl=" https://www.theverge.com/rss/index.xml "/>
            <outline text="Broken" xmlUrl="not a url at all"/>
          </outline>
          <outline text="News">
            <outline text="Ars again" xmlUrl="HTTPS://feeds.arstechnica.com/arstechnica/index"/>
            <outline text="BBC" url="feed://feeds.bbci.co.uk/news/rss.xml"/>
            <outline text="site" type="link" url="https://bbc.co.uk"/>
          </outline>
          <outline text="Untitled" xmlUrl=""/>
        </body>
      """.utf8))  // no closing </opml>
    let (service, store) = makeService()

    let first = try await service.importOPML(data)

    #expect(first.added == 3)
    #expect(first.skipped == 2)  // Ars duplicate + link outline
    #expect(first.failed == 2)  // "not a url at all", empty xmlUrl
    #expect(first.foldersCreated == 2)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == [["Tech & Science"], ["News"]])
    #expect(Set(snapshot.entry("https://feeds.arstechnica.com/arstechnica/index")?.folders ?? []) == [["Tech & Science"], ["News"]])
    #expect(snapshot.entry("http://feeds.bbci.co.uk/news/rss.xml")?.folders == [["News"]])

    let second = try await service.importOPML(data)
    #expect(second.added == 0)
    #expect(second.skipped == 5)  // 3 already subscribed + duplicate + link
    #expect(second.failed == 2)
    #expect(second.foldersCreated == 0)
    #expect(second.membershipsCreated == 0)
    #expect(await store.librarySnapshot() == snapshot)
  }

  @Test
  func nonOPMLAndEmptyDataThrow() async throws {
    let (service, _) = makeService()

    await #expect(throws: OPMLError.empty) {
      try await service.importOPML(Data("  \n ".utf8))
    }
    await #expect(throws: OPMLError.notOPML) {
      try await service.importOPML(Data("just some text, no markup".utf8))
    }
    await #expect(throws: OPMLError.notOPML) {
      try await service.importOPML(Data("<html><body><p>Not OPML</p></body></html>".utf8))
    }
  }

  @Test
  func emptyButValidOPMLImportsNothing() async throws {
    let (service, store) = makeService()
    let summary = try await service.importOPML(opml(""))
    #expect(summary == OPMLImportSummary())
    #expect(await store.librarySnapshot() == OPMLLibrarySnapshot())
  }
}

/// Fatal XML errors mid-file, with valid content after them. Parsing stops at the first error on
/// every platform, so only entries before it import and nothing after it gets misfiled.
struct OPMLFatalErrorTests {
  private func importing(_ brokenLine: String) async throws -> (OPMLImportSummary, OPMLLibrarySnapshot) {
    let data = opml("""
      <outline text="Before" xmlUrl="https://example.com/before.xml"/>
      <outline text="News">
        <outline text="A" xmlUrl="https://example.com/a.xml"/>
        \(brokenLine)
        <outline text="C" xmlUrl="https://example.com/c.xml"/>
      </outline>
      <outline text="Tech">
        <outline text="D" xmlUrl="https://example.com/d.xml"/>
      </outline>
      <outline text="After" xmlUrl="https://example.com/after.xml"/>
    """)
    let (service, store) = makeService()
    let summary = try await service.importOPML(data)
    return (summary, await store.librarySnapshot())
  }

  private func expectOnlyEntriesBeforeTheError(_ summary: OPMLImportSummary, _ snapshot: OPMLLibrarySnapshot) {
    #expect(summary.recoveredFromMalformedXML)
    #expect(summary.addedFeeds == ["https://example.com/before.xml", "https://example.com/a.xml"])
    #expect(summary.skipped == 0)
    #expect(summary.failed == 0)
    #expect(snapshot.folders == [["News"]])
    #expect(snapshot.entry("https://example.com/before.xml")?.folders == [])
    #expect(snapshot.entry("https://example.com/a.xml")?.folders == [["News"]])
  }

  @Test
  func unquotedAttribute() async throws {
    let (summary, snapshot) = try await importing(#"<outline text="Bad" xmlUrl=https://example.com/bad.xml />"#)
    expectOnlyEntriesBeforeTheError(summary, snapshot)
  }

  @Test
  func lessThanInsideAttributeValue() async throws {
    let (summary, snapshot) = try await importing(#"<outline text="A <b>bold</b> name" xmlUrl="https://example.com/bold.xml"/>"#)
    expectOnlyEntriesBeforeTheError(summary, snapshot)
  }

  @Test
  func strayEndTag() async throws {
    let (summary, snapshot) = try await importing("</outline></outline>")
    expectOnlyEntriesBeforeTheError(summary, snapshot)
  }

  @Test
  func reimportAfterFatalErrorIsStillIdempotent() async throws {
    let data = opml("""
      <outline text="A" xmlUrl="https://example.com/a.xml"/>
      <outline text="Bad" xmlUrl=unquoted />
      <outline text="C" xmlUrl="https://example.com/c.xml"/>
    """)
    let (service, store) = makeService()
    _ = try await service.importOPML(data)
    let before = await store.librarySnapshot()

    let again = try await service.importOPML(data)

    #expect(again.added == 0)
    #expect(again.skipped == 1)
    #expect(await store.librarySnapshot() == before)
  }
}

/// OPML never needs a DTD; every DOCTYPE is stripped before parsing.
struct OPMLDoctypeTests {
  @Test
  func everyDoctypeIsStrippedSoAttlistDefaultsCannotInjectFeeds() async throws {
    let xml = """
    <?xml version="1.0"?>
    <!DOCTYPE a>
    <!DOCTYPE opml [
      <!ATTLIST outline xmlUrl CDATA "https://injected.example.com/feed">
      <!ENTITY xxe SYSTEM "file:///etc/passwd">
    ]>
    <opml version="2.0"><body>
      <outline text="Folder">
        <outline text="X &xxe; Y" xmlUrl="https://x.example.com/feed"/>
      </outline>
    </body></opml>
    """
    #expect(!String(decoding: try #require(OPMLInputSanitizer.sanitizedUTF8(from: Data(xml.utf8))), as: UTF8.self)
      .localizedCaseInsensitiveContains("doctype"))

    let (service, store) = makeService()
    let summary = try await service.importOPML(Data(xml.utf8))

    #expect(summary.added == 1)
    #expect(summary.failed == 0)
    #expect(summary.recoveredFromMalformedXML == false)
    let snapshot = await store.librarySnapshot()
    #expect(snapshot.folders == [["Folder"]])
    #expect(snapshot.feeds.map(\.feed.normalizedURL) == ["https://x.example.com/feed"])
    #expect(!snapshot.feeds.contains { $0.feed.normalizedURL.contains("injected") })
    #expect(snapshot.feeds.first?.feed.title == "X &xxe; Y")  // undeclared entity kept literal
  }

  @Test
  func bracketInsideQuotedEntityValueDoesNotEndTheDoctype() async throws {
    let xml = """
    <!DOCTYPE opml [ <!ENTITY q "]>"> <!-- a ]> comment --> <!ENTITY r ']>'> ]>
    <opml version="2.0"><body>
      <outline text="X" xmlUrl="https://x.example.com/feed"/>
    </body></opml>
    """
    let (service, store) = makeService()

    let summary = try await service.importOPML(Data(xml.utf8))

    #expect(summary.added == 1)
    #expect(summary.recoveredFromMalformedXML == false)
    #expect(await store.librarySnapshot().feeds.first?.feed.title == "X")
  }

  @Test
  func doctypeStripperHandlesCaseAndExternalIDs() {
    let input = #"<!doctype opml SYSTEM "http://e.com/x.dtd"><!DocType opml PUBLIC "-//X//EN" "x.dtd" [<!ENTITY a "b">]><opml/>"#
    #expect(OPMLInputSanitizer.removingDoctypes(input) == "<opml/>")
  }
}
