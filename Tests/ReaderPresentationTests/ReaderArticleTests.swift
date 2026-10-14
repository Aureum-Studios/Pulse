import Foundation
import Testing
@testable import ReaderPresentation

@Suite("Reader document building (AUR-33)")
struct ReaderArticleTests {
  let published = Date(timeIntervalSince1970: 1_760_000_000)  // 2025-10-09T08:53:20Z
  let utc = TimeZone(identifier: "UTC")!
  let enUS = Locale(identifier: "en_US_POSIX")

  func item(
    contentHTML: String? = "<p>Body</p>", summary: String? = nil,
    author: String? = "Jane Doe", source: String? = "Example Blog", isRead: Bool = false,
    isStarred: Bool = false, isSaved: Bool = false
  ) -> ReaderArticle {
    ReaderArticle(
      title: "Hello <World>", author: author, sourceName: source, published: published,
      link: URL(string: "https://example.com/posts/1"), contentHTML: contentHTML, summary: summary,
      isRead: isRead, isStarred: isStarred, isSavedForLater: isSaved)
  }

  func build(_ a: ReaderArticle, textSize: Double = 1.0) -> ReaderRenderedDocument {
    ReaderDocumentBuilder.build(article: a, textSize: textSize, timeZone: utc, locale: enUS)
  }

  @Test func headerShowsAuthorSourceAndPublishDate() {
    let doc = build(item())
    #expect(doc.header == ReaderHeader(title: "Hello <World>", author: "Jane Doe", source: "Example Blog",
                                       publishDate: "Oct 9, 2025"))
    #expect(doc.html.contains(#"<h1 class="reader-title">Hello &lt;World&gt;</h1>"#))
    #expect(doc.html.contains("Jane Doe"))
    #expect(doc.html.contains("Example Blog"))
    #expect(doc.html.contains("Oct 9, 2025"))
  }

  @Test func headerOmitsMissingFieldsAndEscapesThem() {
    let doc = build(item(author: "  ", source: "<b>S</b>"))
    #expect(doc.header.author == nil)
    #expect(doc.html.contains("&lt;b&gt;S&lt;/b&gt;"))
    #expect(!doc.html.contains("<b>S</b>"))
  }

  @Test func bodyIsSanitizedStoredContentWithSummaryFallback() {
    let doc = build(item(contentHTML: #"<p>Hi</p><script>alert(1)</script>"#))
    #expect(doc.html.contains("<p>Hi</p>"))
    #expect(!doc.html.contains("<script>alert"))
    let fallback = build(item(contentHTML: nil, summary: "<p>Sum</p>"))
    #expect(fallback.html.contains("<p>Sum</p>"))
    #expect(fallback.html.contains(#"<base href="https://example.com/posts/1">"#))
  }

  @Test func textSizeFromSettingsDrivesStylesheet() {
    #expect(build(item(), textSize: 1.5).html.contains("font-size: 25.5px"))
    #expect(build(item(), textSize: 1.0).html.contains("font-size: 17px"))
  }

  @Test func directionDetectedFromBody() {
    #expect(build(item(contentHTML: "<p>مرحبا</p>")).html.contains(#"<html dir="rtl">"#))
  }

  @Test func openingMarksUnreadItemRead() {
    #expect(build(item(isRead: false)).marksReadOnOpen)
    #expect(!build(item(isRead: true)).marksReadOnOpen)
  }

  @Test func controlsSurfaceAllActions() {
    let doc = build(item())
    #expect(doc.controls == [.textSize, .share, .openOriginal, .star, .save, .toggleRead])
    #expect(ReaderControl.toggleReadTitle(isRead: true) == "Mark as Unread")
    #expect(ReaderControl.toggleReadTitle(isRead: false) == "Mark as Read")
  }

  @Test(arguments: [nil, "javascript:alert(1)", "file:///etc/passwd", "mailto:a@b.c", "http://:80/x"] as [String?])
  func nonWebLinksHideShareAndOpenOriginal(_ link: String?) {
    var a = item()
    a.link = link.flatMap(URL.init(string:))
    #expect(build(a).controls == [.textSize, .star, .save, .toggleRead])
  }

  @Test func webLinkShowsShareAndOpenOriginal() {
    var a = item()
    a.link = URL(string: "HTTPS://example.com/a")
    #expect(build(a).controls == [.textSize, .share, .openOriginal, .star, .save, .toggleRead])
  }

  @Test func starAndSaveStateComeFromItemState() {
    let off = build(item())
    #expect(!off.isStarred && !off.isSavedForLater)
    let on = build(item(isStarred: true, isSaved: true))
    #expect(on.isStarred && on.isSavedForLater)
    let starredOnly = build(item(isStarred: true, isSaved: false))
    #expect(starredOnly.isStarred && !starredOnly.isSavedForLater)
    let savedOnly = build(item(isStarred: false, isSaved: true))
    #expect(!savedOnly.isStarred && savedOnly.isSavedForLater)
  }

  @Test func starAndSaveTitlesFollowState() {
    #expect(ReaderControl.starTitle(isStarred: false) == "Star")
    #expect(ReaderControl.starTitle(isStarred: true) == "Unstar")
    #expect(ReaderControl.saveTitle(isSavedForLater: false) == "Save for Later")
    #expect(ReaderControl.saveTitle(isSavedForLater: true) == "Remove from Saved for Later")
  }

  @Test func textSizeStepsAreClampedForSettingsPersistence() {
    #expect(ReaderStylesheet.adjustedTextSize(1.0, by: 1) == 1.1)
    #expect(ReaderStylesheet.adjustedTextSize(1.0, by: -1) == 0.9)
    #expect(ReaderStylesheet.adjustedTextSize(0.7, by: 1) == 0.8)
    #expect(ReaderStylesheet.adjustedTextSize(3.0, by: 1) == 3.0)
    #expect(ReaderStylesheet.adjustedTextSize(0.5, by: -1) == 0.5)
  }

  @Test func offGridAndOutOfRangeTextSizesSnapAndClamp() {
    #expect(ReaderStylesheet.adjustedTextSize(1.23, by: 1) == 1.3)
    #expect(ReaderStylesheet.adjustedTextSize(5.0, by: -1) == 2.9)
    #expect(ReaderStylesheet.adjustedTextSize(0.1, by: 1) == 0.6)
    #expect(ReaderStylesheet.adjustedTextSize(.nan, by: 1) == 1.1)
  }

  @Test func contentWinsOverSummary() {
    let doc = build(item(contentHTML: "<p>Full</p>", summary: "<p>Sum</p>"))
    #expect(doc.html.contains("<p>Full</p>"))
    #expect(!doc.html.contains("<p>Sum</p>"))
  }

  @Test func allBlankHeaderRendersNothing() {
    #expect(ReaderHeaderRenderer.html(ReaderHeader(title: nil, author: nil, source: nil, publishDate: nil)) == "")
  }

  @Test func blankSummaryWithoutContentGivesEmptyBody() {
    #expect(build(item(contentHTML: nil, summary: "  \n")).html.contains("</header></body>"))
  }

  @Test func blankContentFallsBackToSummary() {
    #expect(build(item(contentHTML: "  ", summary: "<p>Sum</p>")).html.contains("<p>Sum</p>"))
  }

  @Test func blankSourceIsDropped() {
    let doc = build(item(source: " \n"))
    #expect(doc.header.source == nil)
    #expect(doc.html.contains(#"<p class="reader-meta">Jane Doe · Oct 9, 2025</p>"#))
  }

  @Test func publishDateUsesGivenTimeZone() {
    var a = item()
    a.published = Date(timeIntervalSince1970: 1_760_061_600)  // 2025-10-10T02:00Z = Oct 9 22:00 New York
    let ny = TimeZone(identifier: "America/New_York")!
    #expect(build(a).header.publishDate == "Oct 10, 2025")
    #expect(ReaderDocumentBuilder.build(article: a, textSize: 1, timeZone: ny, locale: enUS).header.publishDate == "Oct 9, 2025")
  }

  @Test func headerRendererOwnsHeaderMarkup() {
    let h = ReaderHeader(title: "A & B", author: nil, source: "S", publishDate: nil)
    #expect(ReaderHeaderRenderer.html(h)
      == #"<header class="reader-header"><h1 class="reader-title">A &amp; B</h1><p class="reader-meta">S</p></header>"#)
  }

  @Test func toggleReadTitlesAreLocalizable() {
    let es = ReaderControl.Titles(
      markRead: "Marcar como leído", markUnread: "Marcar como no leído", star: "Destacar", unstar: "Quitar destacado",
      save: "Guardar", unsave: "Quitar de guardados")
    #expect(ReaderControl.toggleReadTitle(isRead: false, titles: es) == "Marcar como leído")
    #expect(ReaderControl.toggleReadTitle(isRead: true, titles: es) == "Marcar como no leído")
    #expect(ReaderControl.starTitle(isStarred: false, titles: es) == "Destacar")
    #expect(ReaderControl.starTitle(isStarred: true, titles: es) == "Quitar destacado")
    #expect(ReaderControl.saveTitle(isSavedForLater: false, titles: es) == "Guardar")
    #expect(ReaderControl.saveTitle(isSavedForLater: true, titles: es) == "Quitar de guardados")
  }

  @Test func escapeTextEscapesMarkupButNotQuotes() {
    #expect(HTMLSanitizer.escapeText(#"<a href="x">&"#) == #"&lt;a href="x"&gt;&amp;"#)
  }
}
