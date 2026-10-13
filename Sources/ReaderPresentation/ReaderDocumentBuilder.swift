import Foundation

/// Plain snapshot of a stored `Item` + its `ItemState` + feed title. Kept free of SyncStore so this
/// target stays pure Swift (Linux-testable); the app maps its SwiftData models into it.
public struct ReaderArticle: Sendable, Equatable {
  public var title: String?
  public var author: String?
  public var sourceName: String?
  public var published: Date?
  public var link: URL?
  public var contentHTML: String?
  public var summary: String?
  public var isRead: Bool
  public var isStarred: Bool
  public var isSavedForLater: Bool

  public init(
    title: String?, author: String?, sourceName: String?, published: Date?, link: URL?,
    contentHTML: String?, summary: String?, isRead: Bool, isStarred: Bool, isSavedForLater: Bool
  ) {
    self.title = title
    self.author = author
    self.sourceName = sourceName
    self.published = published
    self.link = link
    self.contentHTML = contentHTML
    self.summary = summary
    self.isRead = isRead
    self.isStarred = isStarred
    self.isSavedForLater = isSavedForLater
  }
}

/// Header metadata shown above the article body. Blank fields are `nil`.
public struct ReaderHeader: Sendable, Equatable {
  public var title: String?
  public var author: String?
  public var source: String?
  public var publishDate: String?
}

/// Reader toolbar actions, in display order.
public enum ReaderControl: Sendable, Equatable, CaseIterable {
  case textSize, share, openOriginal, star, save, toggleRead

  public static func toggleReadTitle(isRead: Bool) -> String {
    isRead ? "Mark as Unread" : "Mark as Read"
  }
}

public struct ReaderRenderedDocument: Sendable, Equatable {
  public var html: String
  public var header: ReaderHeader
  public var controls: [ReaderControl]
  /// Opening an unread item marks it read; the caller applies `ItemState.markRead()`.
  public var marksReadOnOpen: Bool
}

/// Builds the renderable reader document from a stored item and `Settings.textSize`.
public enum ReaderDocumentBuilder {
  public static let textSizeStep = 0.1

  public static func build(
    article: ReaderArticle, textSize: Double, dynamicTypeScale: Double = 1.0,
    timeZone: TimeZone = .current, locale: Locale = .current
  ) -> ReaderRenderedDocument {
    let header = ReaderHeader(
      title: nonBlank(article.title), author: nonBlank(article.author), source: nonBlank(article.sourceName),
      publishDate: article.published.map { formatDate($0, timeZone: timeZone, locale: locale) })
    let raw = nonBlank(article.contentHTML) ?? article.summary ?? ""
    let body = HTMLSanitizer.sanitize(raw, baseURL: article.link)
    let html = ReaderDocument.html(
      body: headerHTML(header) + body, baseURL: article.link, direction: TextDirection.detect(in: body),
      stylesheet: ReaderStylesheet(textSize: textSize, dynamicTypeScale: dynamicTypeScale))
    let controls = ReaderControl.allCases.filter { article.link != nil || ($0 != .share && $0 != .openOriginal) }
    return ReaderRenderedDocument(html: html, header: header, controls: controls, marksReadOnOpen: !article.isRead)
  }

  /// New `Settings.textSize` after `steps` taps (±), clamped to the stylesheet range.
  public static func adjustedTextSize(_ current: Double, by steps: Int) -> Double {
    let next = ReaderStylesheet.clamped(current, to: ReaderStylesheet.textSizeRange) + Double(steps) * textSizeStep
    return (ReaderStylesheet.clamped(next, to: ReaderStylesheet.textSizeRange) * 10).rounded() / 10
  }

  static func headerHTML(_ h: ReaderHeader) -> String {
    let meta = [h.author, h.source, h.publishDate].compactMap { $0.map(HTMLSanitizer.escapeAttribute) }
    var out = "<header class=\"reader-header\">"
    if let title = h.title { out += "<h1 class=\"reader-title\">\(HTMLSanitizer.escapeAttribute(title))</h1>" }
    if !meta.isEmpty { out += "<p class=\"reader-meta\">\(meta.joined(separator: " · "))</p>" }
    return out + "</header>"
  }

  static func formatDate(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
    let f = DateFormatter()
    f.locale = locale
    f.timeZone = timeZone
    f.setLocalizedDateFormatFromTemplate("MMMdy")
    return f.string(from: date)
  }

  static func nonBlank(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}
