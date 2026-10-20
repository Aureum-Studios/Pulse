import Foundation
import Testing
import ReaderPresentation

// AUR-39: primary ReaderPresentation suite (SPEC "Testing Decisions → ReaderPresentation").
//
// Behaviour through the module's public seams, one suite per acceptance criterion:
// - Sanitize keeps article structure while stripping unsafe bits (`HTMLSanitizer`, and the body of
//   the document `ReaderDocumentBuilder` renders).
// - Open Original resolves (`OpenOriginal`, agreeing with the rendered controls and the fallback).
// - Next/prev paging within a filtered source list (`ReaderPagingContext`).
// - Text size, appearance and RTL as they appear in the rendered document.
// - Reference-only re-fetch and its failure, ending in Open Original messaging (`ReaderContentLoader`).
// Focused unit tests for each piece live next to it (HTMLSanitizerTests, ReaderArticleTests,
// ReaderPagingContextTests, ReferenceOnlyRefetchTests, ...); the fakes are in RefetchFakes.

private let articleLink = URL(string: "https://example.com/posts/1")!

private func article(
  title: String? = "Title", author: String? = "Author", contentHTML: String?, summary: String? = nil,
  link: URL? = articleLink
) -> ReaderArticle {
  ReaderArticle(
    title: title, author: author, sourceName: "Source", published: nil, link: link, contentHTML: contentHTML,
    summary: summary, isRead: false, isStarred: false, isSavedForLater: false)
}

private func render(_ a: ReaderArticle, textSize: Double = 1.0, dynamicTypeScale: Double = 1.0) -> ReaderRenderedDocument {
  ReaderDocumentBuilder.build(
    article: a, textSize: textSize, dynamicTypeScale: dynamicTypeScale, timeZone: TimeZone(identifier: "UTC")!,
    locale: Locale(identifier: "en_US_POSIX"))
}

/// The part of a rendered document between `open` and `close` (e.g. the `<body>` or `<style>`).
private func section(_ html: String, from open: String, to close: String) throws -> Substring {
  let start = try #require(html.range(of: open)).upperBound
  let end = try #require(html.range(of: close, range: start..<html.endIndex)).lowerBound
  return html[start..<end]
}

// MARK: - Sanitize keeps article structure while stripping unsafe bits

@Suite("AUR-39 · Sanitize keeps structure, strips unsafe bits")
struct SanitizeKeepsStructureTests {
  /// A realistic article, piece by piece: what the feed sent and what the reader keeps of it.
  static let fixture: [(sent: String, kept: String)] = [
    ("<article>", "<article>"),
    (#"<h2 id="intro" onclick="steal()">Intro</h2>"#, "<h2>Intro</h2>"),
    (
      #"<p class="lead" style="color:red">First <strong>bold</strong>, <em>em</em> and a <a href="/about" target="_blank" onmouseover="x()">link</a>.</p>"#,
      #"<p>First <strong>bold</strong>, <em>em</em> and a <a href="https://example.com/about">link</a>.</p>"#
    ),
    ("<script>document.cookie</script>", ""),
    (
      #"<figure><img src="/img/hero.jpg" alt="Hero" width="640" height="360" onerror="x()"><figcaption>Caption</figcaption></figure>"#,
      #"<figure><img src="https://example.com/img/hero.jpg" alt="Hero" width="640" height="360" loading="lazy" decoding="async"><figcaption>Caption</figcaption></figure>"#
    ),
    (
      #"<ol start="3"><li>Three</li><li><a href="javascript:alert(1)">Four</a></li></ol>"#,
      #"<ol start="3"><li>Three</li><li><a>Four</a></li></ol>"#
    ),
    ("<blockquote><p>Quote</p><cite>Someone</cite></blockquote>", "<blockquote><p>Quote</p><cite>Someone</cite></blockquote>"),
    (#"<iframe src="https://ads.example/x">ad</iframe>"#, ""),
    ("<pre><code>let x = 1 &lt; 2</code></pre>", "<pre><code>let x = 1 &lt; 2</code></pre>"),
    (
      #"<table><thead><tr><th scope="col">H</th></tr></thead><tbody><tr><td colspan="2" bgcolor="red">C</td></tr></tbody></table>"#,
      #"<table><thead><tr><th scope="col">H</th></tr></thead><tbody><tr><td colspan="2">C</td></tr></tbody></table>"#
    ),
    (#"<img src="https://pixel.wp.com/g.gif">"#, ""),
    (#"<form action="/x"><input name="q"><button>Go</button></form>"#, ""),
    ("<!-- tracking comment -->", ""),
    (#"<p dir="rtl" lang="he">שלום</p>"#, #"<p dir="rtl" lang="he">שלום</p>"#),
    (#"<font color="red"><p>Unwrapped</p></font>"#, "<p>Unwrapped</p>"),
    ("<p>End<br/>line</p>", "<p>End<br>line</p>"),
    ("</article>", "</article>"),
  ]

  @Test func wholeArticleKeepsItsStructureAndLosesOnlyTheUnsafeParts() {
    let sent = Self.fixture.map(\.sent).joined()
    let kept = Self.fixture.map(\.kept).joined()
    #expect(HTMLSanitizer.sanitize(sent, baseURL: articleLink) == kept)
  }

  @Test(arguments: fixture)
  func eachPieceIsKeptOrStripped(_ sent: String, _ kept: String) {
    #expect(HTMLSanitizer.sanitize(sent, baseURL: articleLink) == kept)
  }

  @Test func unsafeBitsNestedInsideStructureLeaveTheStructureIntact() {
    let cases: [(String, String)] = [
      ("<ul><li>a<script>x()</script></li><li onclick=x>b<iframe></iframe></li></ul>", "<ul><li>a</li><li>b</li></ul>"),
      ("<table><tr><td><form><input>gone</form>cell</td></tr></table>", "<table><tr><td>cell</td></tr></table>"),
      (#"<blockquote><p>q<style>p{}</style><img src="x.gif" width="1" height="1"></p></blockquote>"#, "<blockquote><p>q</p></blockquote>"),
      (#"<h3><a href="data:text/html,x"><em>t</em></a></h3>"#, "<h3><a><em>t</em></a></h3>"),
    ]
    for (sent, kept) in cases {
      #expect(HTMLSanitizer.sanitize(sent, baseURL: articleLink) == kept, "\(sent)")
    }
  }

  /// Stored content is re-rendered on every open: sanitizing already-sanitized output changes nothing.
  @Test(arguments: [fixture.map(\.sent).joined()] + xssCorpus)
  func sanitizingIsStableOnItsOwnOutput(_ html: String) {
    let once = HTMLSanitizer.sanitize(html, baseURL: articleLink)
    #expect(HTMLSanitizer.sanitize(once, baseURL: articleLink) == once)
  }

  @Test func renderedDocumentBodyIsTheSanitizedArticleUnderTheHeader() throws {
    let sent = Self.fixture.map(\.sent).joined()
    let doc = render(article(contentHTML: sent))
    let body = try section(doc.html, from: "<body>", to: "</body>")
    #expect(body.hasSuffix(Self.fixture.map(\.kept).joined()))
    #expect(body.hasPrefix(#"<header class="reader-header">"#))
    #expect(dangerousMarkers(String(body)).isEmpty, "\(body)")
  }

  @Test func summaryFallbackIsSanitizedTheSameWay() throws {
    let doc = render(article(contentHTML: "  ", summary: #"<p onclick="x">Sum <img src="/a.png"></p><script>x</script>"#))
    let body = try section(doc.html, from: "</header>", to: "</body>")
    #expect(body == #"<p>Sum <img src="https://example.com/a.png" loading="lazy" decoding="async"></p>"#)
  }
}

// MARK: - Open Original resolves

@Suite("AUR-39 · Open Original resolves")
struct OpenOriginalResolvesTests {
  static let links: [String?] = [
    "https://example.com/posts/1", "http://example.com/a?b=1#c", "HTTPS://Example.com/Path", nil, "/relative",
    "https://", "javascript:alert(1)", "mailto:a@b.c", "file:///etc/passwd", "ftp://example.com/x",
  ]

  /// The control is shown exactly when tapping it would open something, on every platform.
  @Test(arguments: links)
  func openOriginalControlIsShownExactlyWhenTheLinkResolves(_ raw: String?) {
    let link = raw.flatMap(URL.init(string:))
    let doc = render(article(contentHTML: "<p>x</p>", link: link))
    for platform in ReaderPlatform.allCases {
      let destination = OpenOriginal.destination(for: link, on: platform)
      #expect(doc.controls.contains(.openOriginal) == (destination != nil), "\(raw ?? "nil") on \(platform)")
    }
  }

  @Test func resolvesToTheItemLinkInSafariOnIOSAndIPadOSAndTheBrowserOnMacOS() {
    let doc = render(article(contentHTML: #"<p><a href="https://elsewhere.example/">other</a></p>"#))
    #expect(doc.controls.contains(.openOriginal))
    #expect(OpenOriginal.destination(for: articleLink, on: .iOS) == .safariViewController(articleLink))
    #expect(OpenOriginal.destination(for: articleLink, on: .iPadOS) == .safariViewController(articleLink))
    #expect(OpenOriginal.destination(for: articleLink, on: .macOS) == .defaultBrowser(articleLink))
  }

  @Test func mixedCaseSchemeResolvesWithItsHostAndPathUnchanged() {
    let link = URL(string: "HTTPS://Example.com/Path?Q=1")!
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: link, on: platform)?.url.absoluteString == "https://Example.com/Path?Q=1")
    }
  }
}

// MARK: - Next / previous within a filtered source

@Suite("AUR-39 · Next/prev and filters")
struct PagingWithFiltersTests {
  struct Row {
    var id: String
    var feed: String
    var isRead: Bool
    var title: String
  }

  /// What a source list shows, in display order: the caller filters, the context pages.
  static let feedRows = [
    Row(id: "a", feed: "f1", isRead: false, title: "Swift 6"),
    Row(id: "b", feed: "f1", isRead: true, title: "Rust"),
    Row(id: "c", feed: "f1", isRead: false, title: "Swift Testing"),
    Row(id: "d", feed: "f2", isRead: false, title: "Go"),
    Row(id: "e", feed: "f1", isRead: false, title: "Kotlin"),
    Row(id: "f", feed: "f1", isRead: true, title: "Swift macros"),
  ]

  static func shown(_ rows: [Row], feed: String, filter: String?) -> [String] {
    rows.filter { $0.feed == feed }
      .filter { row in
        switch filter {
        case nil: true
        case "unread": !row.isRead
        case let f? where f.hasPrefix("search:"): row.title.localizedCaseInsensitiveContains(f.dropFirst("search:".count))
        default: false
        }
      }
      .map(\.id)
  }

  static func open(_ id: String, feed: String = "f1", filter: String?, rows: [Row] = feedRows) throws
    -> ReaderPagingContext<String>
  {
    try #require(
      ReaderPagingContext(
        source: ReaderPagingSource(.feed(id: feed), filter: filter), orderedItemIDs: shown(rows, feed: feed, filter: filter),
        openedItemID: id))
  }

  static func walk(_ start: ReaderPagingContext<String>, _ step: (ReaderPagingContext<String>) -> ReaderPagingContext<String>?)
    -> [String]
  {
    var ctx = start
    var visited = [ctx.currentItemID]
    while let next = step(ctx) { ctx = next; visited.append(ctx.currentItemID) }
    return visited
  }

  @Test(arguments: [nil, "unread", "search:swift"] as [String?])
  func swipingVisitsExactlyTheFilteredItemsInListOrderBothWays(_ filter: String?) throws {
    let shown = Self.shown(Self.feedRows, feed: "f1", filter: filter)
    let first = try Self.open(try #require(shown.first), filter: filter)
    #expect(Self.walk(first) { $0.advanced() } == shown)
    let last = try Self.open(try #require(shown.last), filter: filter)
    #expect(Self.walk(last) { $0.retreated() } == shown.reversed())
  }

  @Test func theSameItemHasDifferentNeighboursUnderDifferentFilters() throws {
    let all = try Self.open("c", filter: nil)
    #expect((all.previousItemID, all.nextItemID) == ("b", "e"))
    let unread = try Self.open("c", filter: "unread")
    #expect((unread.previousItemID, unread.nextItemID) == ("a", "e"))
    let search = try Self.open("c", filter: "search:swift")
    #expect((search.previousItemID, search.nextItemID) == ("a", "f"))
    #expect(all.source != unread.source && unread.source != search.source)
  }

  @Test func otherFeedsItemsAreNeverPagedTo() throws {
    let ctx = try Self.open("c", filter: "unread")
    #expect(!Self.walk(ctx) { $0.advanced() }.contains("d"))
    #expect(try Self.open("d", feed: "f2", filter: nil).count == 1)
  }

  @Test func itemOutsideTheFilterHasNoPagingContext() {
    let ids = Self.shown(Self.feedRows, feed: "f1", filter: "unread")
    #expect(ReaderPagingContext(source: ReaderPagingSource(.feed(id: "f1"), filter: "unread"), orderedItemIDs: ids, openedItemID: "b") == nil)
  }

  @Test func swipingForwardThenBackReturnsToTheSameContext() throws {
    let ctx = try Self.open("c", filter: "unread")
    #expect(ctx.advanced()?.retreated() == ctx)
    #expect(ctx.retreated()?.advanced() == ctx)
  }

  /// Opening an unread item marks it read; under "Unread" it then leaves the filtered list. The
  /// snapshot keeps paging as shown; after the list refreshes, the reader stays on the item and
  /// swipes continue from where it was.
  @Test func readingAnItemUnderUnreadKeepsPagingFromItsPlace() throws {
    let ctx = try Self.open("c", filter: "unread")
    var rows = Self.feedRows
    rows[2].isRead = true
    #expect((ctx.previousItemID, ctx.nextItemID) == ("a", "e"), "snapshot does not change on its own")

    let refreshed = ctx.refreshed(with: Self.shown(rows, feed: "f1", filter: "unread"))
    #expect(refreshed.currentItemID == "c")
    #expect(refreshed.isDetached)
    #expect((refreshed.previousItemID, refreshed.nextItemID) == ("a", "e"))
    #expect(refreshed.advanced()?.currentItemID == "e")
    #expect(refreshed.retreated()?.currentItemID == "a")
    #expect(refreshed.advanced()?.retreated()?.currentItemID == "a", "c left the list, so back from e is a")
  }
}

// MARK: - Text size, appearance and RTL in the rendered document

@Suite("AUR-39 · Text size, appearance and RTL in the document")
struct DocumentAppearanceTests {
  static func style(_ doc: ReaderRenderedDocument) throws -> Substring {
    try section(doc.html, from: "<style>", to: "</style>")
  }

  static func htmlDirection(_ doc: ReaderRenderedDocument) throws -> Substring {
    try section(doc.html, from: #"<html dir=""#, to: #"">"#)
  }

  @Test(arguments: [
    (1.0, 1.0, "17px"), (1.5, 1.0, "25.5px"), (1.0, 2.0, "34px"), (1.5, 2.0, "51px"),
    (0.1, 1.0, "8.5px"), (10, 1.0, "51px"), (.nan, 1.0, "17px"), (1.0, .infinity, "17px"),
  ] as [(Double, Double, String)])
  func textSizeTimesDynamicTypeIsTheDocumentsBodyFontSize(_ textSize: Double, _ dynamicType: Double, _ px: String) throws {
    let doc = render(article(contentHTML: "<p>x</p>"), textSize: textSize, dynamicTypeScale: dynamicType)
    let css = try Self.style(doc)
    #expect(css.contains("font-size: \(px);"), "\(textSize) × \(dynamicType)")
    #expect(!css.lowercased().contains("nan") && !css.lowercased().contains("inf"))
  }

  /// Text-size taps persist `Settings.textSize`; the next render uses it.
  @Test func textSizeTapsAreReflectedInTheNextRender() throws {
    var textSize = 1.0
    textSize = ReaderStylesheet.adjustedTextSize(textSize, by: 2)
    #expect(try Self.style(render(article(contentHTML: "<p>x</p>"), textSize: textSize)).contains("font-size: 20.4px;"))
    textSize = ReaderStylesheet.adjustedTextSize(textSize, by: -100)
    #expect(try Self.style(render(article(contentHTML: "<p>x</p>"), textSize: textSize)).contains("font-size: 8.5px;"))
    textSize = ReaderStylesheet.adjustedTextSize(textSize, by: 100)
    #expect(try Self.style(render(article(contentHTML: "<p>x</p>"), textSize: textSize)).contains("font-size: 51px;"))
  }

  @Test func documentFollowsSystemLightAndDarkAppearance() throws {
    let css = try Self.style(render(article(contentHTML: "<p>x</p>")))
    #expect(css.contains("color-scheme: light dark"))
    let dark = try section(String(css), from: "@media (prefers-color-scheme: dark)", to: "}\n}")
    #expect(dark.contains("--text:") && dark.contains("--bg:") && dark.contains("--link:"))
    #expect(css.contains("color: var(--text)") && css.contains("background: var(--bg)"))
  }

  /// Layout uses logical sides only, so an RTL document mirrors (quotes and lists indent on the right).
  @Test func stylesheetHasNoPhysicalLeftOrRightSides() throws {
    let css = try Self.style(render(article(contentHTML: "<p>مرحبا</p>")))
    #expect(css.contains("padding-inline-start") && css.contains("border-inline-start"))
    #expect(!css.contains("left") && !css.contains("right"))
  }

  @Test(arguments: [
    ("<p>مرحبا بالعالم</p>", "rtl"),
    ("<p>שלום עולם</p>", "rtl"),
    ("<p>Hello world</p>", "ltr"),
    ("<p>2026 — 42</p>", "auto"),
    // Only what is shown decides: stripped script/style/comment text and attribute values don't.
    ("<script>var english = 1</script><p>مرحبا</p>", "rtl"),
    ("<style>body { color: red }</style><!-- English --><p>שלום</p>", "rtl"),
    (#"<p><img src="/a.png" alt="English alt"> مرحبا</p>"#, "rtl"),
    ("<p>&nbsp;&quot;שלום&quot;</p>", "rtl"),
  ])
  func documentDirectionComesFromTheShownArticleText(_ body: String, _ dir: String) throws {
    #expect(try Self.htmlDirection(render(article(contentHTML: body))) == dir, "\(body)")
  }

  @Test func latinHeaderDoesNotOverrideAnRTLBody() throws {
    let doc = render(article(title: "English title", author: "John Smith", contentHTML: "<p>مرحبا</p>"))
    #expect(try Self.htmlDirection(doc) == "rtl")
  }

  @Test func rtlSummaryFallbackRendersRTL() throws {
    let doc = render(article(contentHTML: nil, summary: "<p>שלום</p>"))
    #expect(try Self.htmlDirection(doc) == "rtl")
  }

  @Test func textSizeAppliesToRTLDocumentsToo() throws {
    let doc = render(article(contentHTML: "<p>مرحبا</p>"), textSize: 1.5)
    #expect(try Self.htmlDirection(doc) == "rtl")
    #expect(try Self.style(doc).contains("font-size: 25.5px;"))
  }
}

// MARK: - Reference-only re-fetch, its failure, and Open Original messaging

@MainActor
@Suite("AUR-39 · Reference-only re-fetch and Open Original messaging")
struct ReferenceOnlyFlowTests {
  static let feedURL = URL(string: "https://example.com/feed.xml")!
  struct Offline: Error {}

  static func reference(link: URL? = articleLink, feedURL: URL? = feedURL) -> ReaderItemReference {
    ReaderItemReference(id: "item-1", feedURL: feedURL, title: "Kept title", summary: "Kept summary", link: link)
  }

  /// Open a reference-only item offline, retry, then learn it left the feed.
  @Test func referenceOnlyItemLoadsFailsRetriesAndEndsOnOpenOriginal() async throws {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()

    let opening = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    #expect(loader.state == .loading(ref))
    #expect(loader.state.loadingMessage == ReaderFallbackCopy.loading)
    await fetcher.finish(0, with: .failure(Offline()))
    await opening.value

    let failed = try #require(loader.state.fallback)
    #expect(failed.reason == .fetchFailed)
    #expect(failed.canRetry)
    #expect(failed.reference.title == "Kept title" && failed.reference.summary == "Kept summary")
    #expect(failed.message == ReaderFallbackCopy.fetchFailed)
    #expect(failed.message.contains("Try again") && failed.message.contains("Open Original"))
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: failed.openOriginalURL, on: platform)?.url == articleLink)
    }

    let retrying = Task { await loader.retry() }
    await fetcher.waitUntilRequested(count: 2)
    #expect(loader.state == .loading(ref))
    await fetcher.finish(1, with: .success(nil))
    await retrying.value

    let gone = try #require(loader.state.fallback)
    #expect(gone.reason == .notInFeed)
    #expect(!gone.canRetry)
    #expect(gone.message == ReaderFallbackCopy.notInFeed)
    #expect(gone.message.contains("Open Original"))
    #expect(gone.openOriginalURL == articleLink)
    #expect(await fetcher.requestedIDs == [ref.id, ref.id])
  }

  /// Re-fetched content is what the reader then renders, sanitized against the item link.
  @Test func refetchedContentRendersAsTheArticle() async throws {
    let fetched = ReaderContent(html: #"<p>Back <img src="/a.png"></p><script>x()</script>"#)
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(fetched)))
    await loader.open(Self.reference(), cachedContent: nil)
    #expect(loader.state == .content(fetched))
    guard case .content(let content) = loader.state else { return }
    let doc = render(article(contentHTML: content.html))
    let body = try section(doc.html, from: "</header>", to: "</body>")
    #expect(body == #"<p>Back <img src="https://example.com/a.png" loading="lazy" decoding="async"></p>"#)
  }

  enum Outcome: CaseIterable, Sendable { case notInFeed, fetchFailed, detached }

  nonisolated static let links: [String?] = [
    "https://example.com/posts/1", "HTTPS://Example.com/p", nil, "/relative", "https://", "javascript:alert(1)",
    "mailto:a@b.c",
  ]

  /// Every fallback offers Open Original exactly when the link resolves, and says so in its copy.
  @Test(arguments: Outcome.allCases, links)
  func fallbackMessageMentionsOpenOriginalExactlyWhenItResolves(_ outcome: Outcome, _ raw: String?) async throws {
    let link = raw.flatMap(URL.init(string:))
    let result: Result<ReaderContent?, any Error> = outcome == .fetchFailed ? .failure(Offline()) : .success(nil)
    let fetcher = ScriptedRefetcher(result: result)
    let loader = ReaderContentLoader(refetcher: fetcher)
    await loader.open(Self.reference(link: link, feedURL: outcome == .detached ? nil : Self.feedURL), cachedContent: nil)

    let fallback = try #require(loader.state.fallback)
    let resolves = OpenOriginal.destination(for: link, on: .iOS) != nil
    #expect((fallback.openOriginalURL != nil) == resolves)
    #expect(fallback.openOriginalURL == OpenOriginal.destination(for: link, on: .macOS)?.url)
    #expect(fallback.message.contains("Open Original") == resolves, "\(fallback.message)")
    #expect(fallback.canRetry == (outcome == .fetchFailed))
    let expected =
      switch (outcome, resolves) {
      case (.fetchFailed, true): ReaderFallbackCopy.fetchFailed
      case (.fetchFailed, false): ReaderFallbackCopy.fetchFailedNoLink
      case (_, true): ReaderFallbackCopy.notInFeed
      case (_, false): ReaderFallbackCopy.notInFeedNoLink
      }
    #expect(fallback.message == expected)
    #expect(await fetcher.requests.count == (outcome == .detached ? 0 : 1))
  }

  @Test func cachedItemNeverShowsLoadingOrFallbackCopy() async {
    let fetcher = ScriptedRefetcher(result: .failure(Offline()))
    let loader = ReaderContentLoader(refetcher: fetcher)
    await loader.open(Self.reference(), cachedContent: ReaderContent(html: "<p>cached</p>"))
    #expect(loader.state.loadingMessage == nil)
    #expect(loader.state.fallback == nil)
    #expect(await fetcher.requests.isEmpty)
  }
}
