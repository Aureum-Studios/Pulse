import Foundation
import Testing
@testable import OPMLService

struct OutlineClassifierTests {
  struct Case: CustomTestStringConvertible, Sendable {
    let label: String
    let attributes: [String: String]
    let hasChildren: Bool
    let expected: OutlineClassifier.Kind

    init(_ label: String, _ attributes: [String: String], children: Bool = false, _ expected: OutlineClassifier.Kind) {
      self.label = label
      self.attributes = attributes
      self.hasChildren = children
      self.expected = expected
    }

    var testDescription: String { label }
  }

  static let cases: [Case] = [
    // Feeds
    Case("xmlUrl", ["text": "A", "xmlUrl": "https://e.com/f"], .feed(rawURL: "https://e.com/f")),
    Case("xmlurl lowercase", ["xmlurl": "https://e.com/f"], .feed(rawURL: "https://e.com/f")),
    Case("xmlUrl wins over url", ["xmlUrl": "https://e.com/x", "url": "https://e.com/u"], .feed(rawURL: "https://e.com/x")),
    Case("xmlUrl with children", ["xmlUrl": "https://e.com/f"], children: true, .feed(rawURL: "https://e.com/f")),
    Case("url untyped", ["url": "https://e.com/f"], .feed(rawURL: "https://e.com/f")),
    Case("url type rss", ["type": "rss", "url": "https://e.com/f"], .feed(rawURL: "https://e.com/f")),
    Case("url feed type with children", ["type": "atom", "url": "https://e.com/f"], children: true, .feed(rawURL: "https://e.com/f")),
    // Missing URL (never folders)
    Case("type rss no url", ["type": "rss", "text": "X"], .feedMissingURL),
    Case("type RSS padded", ["type": " RSS ", "text": "X"], .feedMissingURL),
    Case("type atom no url", ["type": "atom", "text": "X"], .feedMissingURL),
    Case("htmlUrl only", ["text": "X", "htmlUrl": "https://e.com/"], .feedMissingURL),
    Case("empty xmlUrl childless", ["text": "X", "xmlUrl": "  "], .feedMissingURL),
    Case("type rss blank url", ["type": "rss", "text": "X", "url": " "], .feedMissingURL),
    // Not feeds
    Case("link with url", ["type": "link", "text": "Home", "url": "https://e.com/"], .notAFeed),
    Case("include with url", ["type": "include", "url": "https://e.com/x.opml"], .notAFeed),
    Case("link without url", ["type": "link", "text": "Home"], .ignored),
    // Folders
    Case("named folder", ["text": "News"], children: true, .folder(name: "News")),
    Case("title-only folder", ["title": "News"], children: true, .folder(name: "News")),
    Case("nameless folder", [:], children: true, .folder(name: nil)),
    Case("empty folder", ["text": " Empty  Folder "], .folder(name: "Empty Folder")),
    Case("folder with empty xmlUrl", ["text": "News", "xmlUrl": ""], children: true, .folder(name: "News")),
    Case("folder with htmlUrl", ["text": "News", "htmlUrl": "https://e.com/"], children: true, .folder(name: "News")),
    Case("untyped url with children", ["text": "Site", "url": "https://e.com/"], children: true, .folder(name: "Site")),
    Case("entity-decoded name", ["text": "Tech &amp; Science"], children: true, .folder(name: "Tech & Science")),
    // Nothing
    Case("bare outline", [:], .ignored),
    Case("whitespace name", ["text": "   "], .ignored),
  ]

  @Test(arguments: cases)
  func classifies(_ testCase: Case) {
    let children = testCase.hasChildren ? [OPMLOutline(attributes: ["text": "child", "xmlUrl": "https://e.com/c"])] : []
    let outline = OPMLOutline(attributes: testCase.attributes, children: children)
    #expect(OutlineClassifier.classify(outline) == testCase.expected)
  }
}
