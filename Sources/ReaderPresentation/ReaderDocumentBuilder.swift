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

  /// Localization hook: the app passes its localized strings; `.english` is the fallback.
  public struct Titles: Sendable, Equatable {
    public var markRead: String
    public var markUnread: String
    public var star: String
    public var unstar: String
    public var save: String
    public var unsave: String
    public init(markRead: String, markUnread: String, star: String, unstar: String, save: String, unsave: String) {
      self.markRead = markRead
      self.markUnread = markUnread
      self.star = star
      self.unstar = unstar
      self.save = save
      self.unsave = unsave
    }
    public static let english = Titles(
      markRead: "Mark as Read", markUnread: "Mark as Unread", star: "Star", unstar: "Unstar",
      save: "Save for Later", unsave: "Remove from Saved for Later")
  }

  public static func starTitle(isStarred: Bool, titles: Titles = .english) -> String {
    isStarred ? titles.unstar : titles.star
  }

  public static func saveTitle(isSavedForLater: Bool, titles: Titles = .english) -> String {
    isSavedForLater ? titles.unsave : titles.save
  }

  public static func toggleReadTitle(isRead: Bool, titles: Titles = .english) -> String {
    isRead ? titles.markUnread : titles.markRead
  }
}

public struct ReaderRenderedDocument: Sendable, Equatable {
  public var html: String
  public var header: ReaderHeader
  public var controls: [ReaderControl]
  /// Opening an unread item marks it read; the caller applies `ItemState.markRead()`.
  public var marksReadOnOpen: Bool
  /// Current Star / Save state, for the control's selected state and title.
  public var isStarred: Bool
  public var isSavedForLater: Bool
}

/// Builds the renderable reader document from a stored item and `Settings.textSize`.
public enum ReaderDocumentBuilder {
  /// The header metadata, without touching the body HTML.
  public static func header(
    for article: ReaderArticle, timeZone: TimeZone = .current, locale: Locale = .current
  ) -> ReaderHeader {
    ReaderHeader(
      title: nonBlank(article.title), author: nonBlank(article.author), source: nonBlank(article.sourceName),
      publishDate: article.published.map { formatDate($0, timeZone: timeZone, locale: locale) })
  }

  /// The toolbar actions: Share and Open Original only when the item has a web link.
  public static func controls(for article: ReaderArticle) -> [ReaderControl] {
    let hasWebLink = article.link.map(ReaderWebLink.isWebURL) ?? false
    return ReaderControl.allCases.filter { hasWebLink || ($0 != .share && $0 != .openOriginal) }
  }

  public static func build(
    article: ReaderArticle, textSize: Double, dynamicTypeScale: Double = 1.0,
    timeZone: TimeZone = .current, locale: Locale = .current
  ) -> ReaderRenderedDocument {
    let header = header(for: article, timeZone: timeZone, locale: locale)
    let raw = nonBlank(article.contentHTML) ?? nonBlank(article.summary) ?? ""
    let body = HTMLSanitizer.sanitize(raw, baseURL: article.link)
    let html = ReaderDocument.html(
      body: ReaderHeaderRenderer.html(header) + body, baseURL: article.link, direction: TextDirection.detect(in: body),
      stylesheet: ReaderStylesheet(textSize: textSize, dynamicTypeScale: dynamicTypeScale))
    let controls = controls(for: article)
    return ReaderRenderedDocument(html: html, header: header, controls: controls, marksReadOnOpen: !article.isRead,
      isStarred: article.isStarred, isSavedForLater: article.isSavedForLater)
  }

  static func formatDate(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
    // Date.FormatStyle is a Sendable value; Foundation caches the underlying formatter.
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
  }

  static func nonBlank(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}
