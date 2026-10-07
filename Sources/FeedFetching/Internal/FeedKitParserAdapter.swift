import FeedKit
import Foundation

/// Sole FeedKit import site. Maps FeedKit 9.x results onto `ParsedFeedScaffold`.
struct FeedKitParserAdapter: Sendable {
  func parse(data: Data) throws -> ParsedFeedScaffold {
    // FeedKit 9.1.2 exposes FeedParser + Result<Feed, ParserError>
    // (not Feed(data:) / .rdf case from newer sketches).
    switch FeedParser(data: data).parse() {
    case .success(let feed):
      switch feed {
      case .rss(let rss):
        // RDF 1.0 is also surfaced as .rss(RSSFeed) in FeedKit 9.x.
        return ParsedFeedScaffold(format: .rss, title: rss.title)
      case .atom(let atom):
        return ParsedFeedScaffold(format: .atom, title: atom.title)
      case .json(let json):
        return ParsedFeedScaffold(format: .json, title: json.title)
      }
    case .failure(let error):
      throw error
    }
  }
}
