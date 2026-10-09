import Foundation
import OPMLService
import Testing

/// AUR-27 OPML fixture files (`Fixtures/OPML/`) and what importing each into an empty library must
/// produce. One manifest drives every OPML test in the suite, so counts are asserted identically for
/// the in-memory seam store and for SwiftData through `SyncStoreOPMLLibrary`.
struct OPMLFixture: Sendable, CustomTestStringConvertible {
  struct Expected: Sendable {
    var added: Int
    var skipped: Int
    var failed: Int
    var foldersCreated: Int
    var membershipsCreated: Int
    var recoveredFromMalformedXML: Bool
    /// Normalized feed URL → folder names, for the resulting library.
    var feeds: [String: Set<String>]
    /// Every folder in the resulting library, including empty ones.
    var folders: Set<String>
  }

  let fileName: String
  /// `nil` when the file isn't OPML at all and import must throw ``error``.
  let expected: Expected?
  let error: OPMLError?

  var testDescription: String { fileName }

  func data() throws -> Data {
    let base = (fileName as NSString).deletingPathExtension
    let ext = (fileName as NSString).pathExtension
    // Package.swift copies `Fixtures`, so files live under Fixtures/OPML in the bundle.
    guard let url = Bundle.module.url(forResource: base, withExtension: ext, subdirectory: "Fixtures/OPML") else {
      Issue.record("Missing OPML fixture \(fileName) in Bundle.module")
      throw CocoaError(.fileNoSuchFile)
    }
    return try Data(contentsOf: url)
  }

  // MARK: - Fixtures

  /// Well-formed OPML 2.0: nested folders (every-ancestor rule), a renamed feed (`text` ≠ `title`),
  /// a feed listed in two folders, an empty folder, an unfiled feed.
  static let libraryNested = OPMLFixture(
    fileName: "library-nested.opml",
    expected: Expected(
      added: 5,
      skipped: 1,  // The Verge again, under News (its membership still applies)
      failed: 0,
      foldersCreated: 4,
      membershipsCreated: 7,
      recoveredFromMalformedXML: false,
      feeds: [
        "https://daringfireball.net/feeds/main": [],
        "https://www.theverge.com/rss/index.xml": ["Tech", "News"],
        "https://www.swift.org/atom.xml": ["Tech", "Swift"],
        "https://www.swiftbysundell.com/rss": ["Tech", "Swift"],
        "https://feeds.bbci.co.uk/news/rss.xml": ["News"],
      ],
      folders: ["Tech", "Swift", "News", "Read Later Sources"]
    ),
    error: nil
  )

  /// OPML 1.0 variant: ISO-8859-1 bytes, no `<head>`, upper-case `XMLURL`, `url` instead of
  /// `xmlUrl`, a `feed://` URL and a protocol-relative one.
  static let variantOPML1Latin1 = OPMLFixture(
    fileName: "variant-opml1-latin1.opml",
    expected: Expected(
      added: 3,
      skipped: 0,
      failed: 0,
      foldersCreated: 1,
      membershipsCreated: 2,
      recoveredFromMalformedXML: false,
      feeds: [
        "https://cafe.example.com/feed.xml": [],
        "http://radio.example.org/podcast.xml": ["Podcasts"],
        "https://cdn.example.net/rss": ["Podcasts"],
      ],
      folders: ["Podcasts"]
    ),
    error: nil
  )

  /// Download cut off mid-attribute: everything before the break imports, the cut entry doesn't.
  static let malformedTruncated = OPMLFixture(
    fileName: "malformed-truncated.opml",
    expected: Expected(
      added: 2,
      skipped: 0,
      failed: 0,
      foldersCreated: 1,
      membershipsCreated: 2,
      recoveredFromMalformedXML: true,
      feeds: [
        "https://feeds.arstechnica.com/arstechnica/index": ["Tech"],
        "https://sixcolors.com/feed": ["Tech"],
      ],
      folders: ["Tech"]
    ),
    error: nil
  )

  /// Hand-edited file: BOM + leading whitespace, DOCTYPE, `&eacute;`, a bare `&`, a duplicate in a
  /// different spelling, missing / unsupported / relative URLs, `link` and `include` outlines, and an
  /// unclosed outline plus no `</opml>` at the end.
  static let malformedMessy = OPMLFixture(
    fileName: "malformed-messy.opml",
    expected: Expected(
      added: 3,  // Ars, Café Tech, Unfiled
      skipped: 3,  // Ars again (duplicate), Homepage (link), Blogroll (include)
      failed: 4,  // empty xmlUrl, mailto:, relative with no base, javascript:
      foldersCreated: 2,
      membershipsCreated: 3,  // Ars → both folders, Café Tech → Tech & Science
      recoveredFromMalformedXML: true,
      feeds: [
        "https://feeds.arstechnica.com/arstechnica/index": ["Tech & Science", "News"],
        "https://example.com/cafe.xml?lang=en&format=rss": ["Tech & Science"],
        "https://unfiled.example.org/rss": [],
      ],
      folders: ["Tech & Science", "News"]
    ),
    error: nil
  )

  /// Valid OPML with an empty body.
  static let emptyBody = OPMLFixture(
    fileName: "empty-body.opml",
    expected: Expected(
      added: 0, skipped: 0, failed: 0, foldersCreated: 0, membershipsCreated: 0,
      recoveredFromMalformedXML: false, feeds: [:], folders: []
    ),
    error: nil
  )

  /// A saved web page instead of an OPML file.
  static let notOPML = OPMLFixture(fileName: "not-opml.html", expected: nil, error: .notOPML)

  static let all: [OPMLFixture] = [
    libraryNested, variantOPML1Latin1, malformedTruncated, malformedMessy, emptyBody, notOPML,
  ]
  static let importable: [OPMLFixture] = all.filter { $0.expected != nil }
  static let malformed: [OPMLFixture] = [malformedTruncated, malformedMessy]
}
