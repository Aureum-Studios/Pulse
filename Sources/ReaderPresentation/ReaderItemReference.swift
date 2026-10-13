import Foundation

/// The lightweight fields the reader always has for an item, including a reference-only one whose
/// heavy content was dropped by retention (or a kept starred/saved item restored from sync).
public struct ReaderItemReference: Sendable, Equatable {
  public var id: String
  /// The feed to re-fetch from; `nil` when the item is detached (unsubscribed but kept).
  public var feedURL: URL?
  public var title: String?
  /// Bounded summary kept on reference-only items.
  public var summary: String?
  public var link: URL?

  public init(id: String, feedURL: URL?, title: String?, summary: String?, link: URL?) {
    self.id = id
    self.feedURL = feedURL
    self.title = title
    self.summary = summary
    self.link = link
  }
}

/// Article body for the reader (unsanitized; render through the reader's sanitizer).
public struct ReaderContent: Sendable, Equatable {
  public var html: String
  public var imageURL: URL?

  public init(html: String, imageURL: URL? = nil) {
    self.html = html
    self.imageURL = imageURL
  }

  /// No readable text and no media: blank, or markup-only such as `<p></p>` or `<p>&nbsp;</p>`.
  /// A cheap tag-strip heuristic, not sanitizing (that is the reader's sanitizer's job).
  var isEmpty: Bool {
    let lowered = html.lowercased()
    if Self.mediaTags.contains(where: { lowered.contains("<\($0)") }) { return false }
    let text = html
      .replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
      .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
      .replacingOccurrences(of: "&(nbsp|#160|#xa0|ensp|emsp|thinsp|zwnj|zwj|#8203|#x200b);", with: "", options: [.regularExpression, .caseInsensitive])
    return text.trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{00A0}", "\u{200B}"])).isEmpty
  }

  private static let mediaTags = ["img", "picture", "video", "audio", "iframe", "embed", "object", "svg"]
}

/// Re-fetches an item's feed and returns that item's content.
///
/// Return `nil` when the feed no longer contains the item; throw when the fetch itself failed.
/// The app wires this to FeedFetching and stores what it gets back (`Item.storeFullContent`).
public protocol ReaderContentRefetching: Sendable {
  func refetchContent(for reference: ReaderItemReference) async throws -> ReaderContent?
}
