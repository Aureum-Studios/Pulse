import Foundation
import Testing
@testable import ReaderPresentation

/// Re-fetch / fallback tests (AUR-35, stories 67–68, 81–82).
@MainActor
struct ReferenceOnlyRefetchTests {
  static let link = URL(string: "https://example.com/posts/42")!
  static let feedURL = URL(string: "https://example.com/feed.xml")!

  static func reference(id: String = "item-42", link: URL? = link, summary: String? = "Short summary") -> ReaderItemReference {
    ReaderItemReference(id: id, feedURL: feedURL, title: "A title", summary: summary, link: link)
  }

  /// Waits until `loader` shows `expected`. Bounded like `GatedRefetcher.waitUntilRequested`: a state
  /// that never arrives records a failure at the caller instead of hanging the run.
  static func waitUntil(
    _ loader: ReaderContentLoader, shows expected: ReaderContentState,
    timeout: Duration = .seconds(10), sourceLocation: SourceLocation = #_sourceLocation
  ) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while loader.state != expected {
      guard ContinuousClock.now < deadline else {
        Issue.record("expected \(expected), still \(loader.state)", sourceLocation: sourceLocation)
        return false
      }
      try? await Task.sleep(for: .milliseconds(1))
    }
    return true
  }

  @Test
  func cachedContentIsShownWithoutRefetching() async {
    let fetcher = ScriptedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let cached = ReaderContent(html: "<p>cached</p>")
    await loader.open(Self.reference(), cachedContent: cached)
    #expect(loader.state == .content(cached))
    #expect(await fetcher.requests.isEmpty)
  }

  @Test
  func referenceOnlyItemShowsLoadingWhileRefetchIsInFlight() async throws {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let task = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested()
    #expect(loader.state == .loading(ref))
    #expect(loader.state.loadingMessage == ReaderFallbackCopy.loading)
    let fresh = ReaderContent(html: "<p>fresh</p>")
    await fetcher.finish(with: .success(fresh))
    await task.value
    #expect(loader.state == .content(fresh))
    #expect(await fetcher.requestedIDs == [ref.id])
  }

  @Test
  func itemNoLongerInFeedFallsBackToReferenceWithOpenOriginal() async {
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(nil)))
    let ref = Self.reference()
    await loader.open(ref, cachedContent: nil)
    guard case .fallback(let fallback) = loader.state else {
      Issue.record("expected fallback, got \(loader.state)"); return
    }
    #expect(fallback.reason == .notInFeed)
    #expect(fallback.reference == ref)
    #expect(fallback.reference.summary == "Short summary")
    #expect(fallback.openOriginalURL == Self.link)
    #expect(fallback.message == ReaderFallbackCopy.notInFeed)
    #expect(fallback.message.contains("Open Original"))
  }

  @Test
  func fetchFailureFallsBackWithDistinctMessage() async {
    struct Offline: Error {}
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .failure(Offline())))
    await loader.open(Self.reference(), cachedContent: nil)
    guard case .fallback(let fallback) = loader.state else {
      Issue.record("expected fallback, got \(loader.state)"); return
    }
    #expect(fallback.reason == .fetchFailed)
    #expect(fallback.message == ReaderFallbackCopy.fetchFailed)
    #expect(fallback.message != ReaderFallbackCopy.notInFeed)
    #expect(fallback.openOriginalURL == Self.link)
  }

  @Test
  func emptyRefetchedBodyCountsAsNotInFeed() async {
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(ReaderContent(html: "  \n "))))
    await loader.open(Self.reference(), cachedContent: nil)
    #expect(loader.state.fallback?.reason == .notInFeed)
  }

  @Test
  func itemWithoutFeedSkipsRefetchAndFallsBack() async {
    let fetcher = ScriptedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let orphan = ReaderItemReference(id: "kept", feedURL: nil, title: "Starred", summary: nil, link: Self.link)
    await loader.open(orphan, cachedContent: nil)
    #expect(await fetcher.requests.isEmpty)
    #expect(loader.state.fallback?.reason == .notInFeed)
    #expect(loader.state.fallback?.openOriginalURL == Self.link)
  }

  @Test
  func fallbackWithoutUsableLinkHasNoOpenOriginal() async {
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(nil)))
    await loader.open(Self.reference(link: URL(string: "javascript:alert(1)")), cachedContent: nil)
    #expect(loader.state.fallback?.openOriginalURL == nil)
    #expect(loader.state.fallback?.message == ReaderFallbackCopy.notInFeedNoLink)
  }

  @Test
  func staleRefetchDoesNotOverwriteNewerItem() async {
    let slow = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: slow)
    let first = Self.reference(id: "first")
    let firstTask = Task { await loader.open(first, cachedContent: nil) }
    await slow.waitUntilRequested()
    let secondContent = ReaderContent(html: "<p>second</p>")
    let secondOpen = Task { await loader.open(Self.reference(id: "second"), cachedContent: secondContent) }
    guard await Self.waitUntil(loader, shows: .content(secondContent)) else { return }
    await secondOpen.value
    await slow.finish(with: .success(ReaderContent(html: "<p>first</p>")))
    await firstTask.value
    #expect(loader.state == .content(secondContent))
  }

  @Test
  func retryAfterFailureRefetchesAgain() async {
    struct Offline: Error {}
    let fetcher = ScriptedRefetcher(result: .failure(Offline()))
    let loader = ReaderContentLoader(refetcher: fetcher)
    await loader.open(Self.reference(), cachedContent: nil)
    let fresh = ReaderContent(html: "<p>ok</p>")
    await fetcher.setResult(.success(fresh))
    await loader.retry()
    #expect(loader.state == .content(fresh))
    #expect(await fetcher.requests.count == 2)
  }

  @Test
  func retryWhileLoadingLetsOnlyTheRetryResultWin() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let openTask = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    let retryTask = Task { await loader.retry() }
    await fetcher.waitUntilRequested(count: 2)
    let retried = ReaderContent(html: "<p>retried</p>")
    await fetcher.finish(1, with: .success(retried))
    await retryTask.value
    await fetcher.finish(0, with: .success(ReaderContent(html: "<p>original</p>")))
    await openTask.value
    #expect(loader.state == .content(retried))
  }

  @Test
  func cancelledRetryAfterFailureRestoresTheRetryableFallback() async throws {
    struct Offline: Error {}
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let openTask = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    await fetcher.finish(0, with: .failure(Offline()))
    await openTask.value
    let failed = try #require(loader.state.fallback)
    #expect(failed.reason == .fetchFailed)

    let retryTask = Task { await loader.retry() }
    await fetcher.waitUntilRequested(count: 2)
    #expect(loader.state == .loading(ref))
    retryTask.cancel()
    await fetcher.finish(1, with: .failure(CancellationError()))
    await retryTask.value
    #expect(loader.state == .fallback(failed))
    #expect(loader.state.fallback?.canRetry == true)
  }

  @Test(arguments: [
    Result<ReaderContent?, any Error>.success(ReaderContent(html: "<p>late</p>")),
    .success(nil), .failure(CancellationError()), .failure(URLError(.timedOut)),
  ])
  func cancelledOpenNeverSticksOnLoadingOrReportsFailure(_ result: Result<ReaderContent?, any Error>) async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let task = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested()
    task.cancel()
    await fetcher.finish(with: result)
    await task.value
    // Back to the state before the re-fetch began (nothing shown yet for this item).
    #expect(loader.state == .idle)
  }

  @Test(arguments: [
    Result<ReaderContent?, any Error>.success(ReaderContent(html: "<p>original</p>")),
    .failure(URLError(.timedOut)),
  ])
  func cancelledRetryIssuedWhileOpenIsLoadingNeverSticksOnLoading(_ original: Result<ReaderContent?, any Error>) async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let openTask = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    let retryTask = Task { await loader.retry() }
    await fetcher.waitUntilRequested(count: 2)
    retryTask.cancel()
    await fetcher.finish(1, with: .failure(CancellationError()))
    await retryTask.value
    await fetcher.finish(0, with: original)
    await openTask.value
    #expect(loader.state.loadingMessage == nil, "stuck on \(loader.state)")
    // Nothing settled for this item before the retry, so it goes back to `.idle`.
    #expect(loader.state == .idle)
  }

  @Test
  func cancelledOpenNeverRestoresThePreviousItemsContent() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let cached = ReaderContent(html: "<p>a</p>")
    // Off the test's own await: a cached open that regresses into a re-fetch would block on the gate forever.
    let cachedOpen = Task { await loader.open(Self.reference(id: "a"), cachedContent: cached) }
    guard await Self.waitUntil(loader, shows: .content(cached)) else { return }
    await cachedOpen.value
    let task = Task { await loader.open(Self.reference(id: "b"), cachedContent: nil) }
    await fetcher.waitUntilRequested()
    task.cancel()
    await fetcher.finish(with: .success(ReaderContent(html: "<p>b</p>")))
    await task.value
    #expect(loader.state == .idle)
  }

  @Test
  func cancelledRetrySupersededByANewerOpenDoesNotRestoreOverIt() async {
    struct Offline: Error {}
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let openTask = Task { await loader.open(Self.reference(id: "a"), cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    await fetcher.finish(0, with: .failure(Offline()))
    await openTask.value
    let retryTask = Task { await loader.retry() }
    await fetcher.waitUntilRequested(count: 2)
    let other = ReaderContent(html: "<p>b</p>")
    let otherOpen = Task { await loader.open(Self.reference(id: "b"), cachedContent: other) }
    guard await Self.waitUntil(loader, shows: .content(other)) else { return }
    await otherOpen.value
    retryTask.cancel()
    await fetcher.finish(1, with: .failure(CancellationError()))
    await retryTask.value
    #expect(loader.state == .content(other))
  }

  /// AUR-78 (mutant K09): a cancelled open already superseded by a newer open that is still loading
  /// must not restore `settled` over that newer open's `.loading`.
  @Test
  func cancelledOpenSupersededByANewerLoadingOpenDoesNotRestoreOverIt() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let refA = Self.reference(id: "a")
    let refB = Self.reference(id: "b")
    let openA = Task { await loader.open(refA, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 1)
    let openB = Task { await loader.open(refB, cachedContent: nil) }
    await fetcher.waitUntilRequested(count: 2)
    guard await Self.waitUntil(loader, shows: .loading(refB)) else { return }
    openA.cancel()
    await fetcher.finish(0, with: .success(ReaderContent(html: "<p>a</p>")))
    // A's completion has been fully processed before asserting; A's gate is already open, so this can't hang.
    await openA.value
    #expect(loader.state == .loading(refB))
    let contentB = ReaderContent(html: "<p>b</p>")
    await fetcher.finish(1, with: .success(contentB))
    guard await Self.waitUntil(loader, shows: .content(contentB)) else { return }
    await openB.value
    #expect(await fetcher.requestedIDs == ["a", "b"])
  }

  @Test
  func bareCancellationErrorWithoutCallerCancellationIsFetchFailed() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let task = Task { await loader.open(Self.reference(), cachedContent: nil) }
    await fetcher.waitUntilRequested()
    await fetcher.finish(with: .failure(CancellationError()))
    await task.value
    #expect(loader.state.fallback?.reason == .fetchFailed)
  }

  /// Bodies that sanitize to nothing readable (no text, no surviving image) fall back.
  @Test(arguments: [
    "<p></p>", "<div> <br/> </div>", "<p>&nbsp;</p>", "<!-- x --><span></span>",
    "<p>&NonBreakingSpace;</p>", "<p>&#00160;</p>", "<p>&nbsp</p>", "<p>&#8203;&#xFEFF;</p>",
    "<p>&ensp;&emsp;&thinsp;</p>", "<p>&zwnj;&ZeroWidthSpace;</p>", "<p>\u{00AD}&shy;&#173;</p>",
    #"<video src="https://e.com/v.mp4"></video>"#, #"<audio src="https://e.com/a.mp3"></audio>"#,
    #"<iframe src="https://e.com/embed"></iframe>"#, #"<svg viewBox="0 0 1 1"><path d="M0 0"/></svg>"#,
    #"<object data="https://e.com/x.swf"></object>"#, #"<embed src="https://e.com/x.swf">"#,
    #"<img src="https://e.com/p.gif" width="1" height="1">"#, #"<img src="https://pixel.wp.com/g.gif">"#,
    #"<img src="javascript:alert(1)">"#, #"<!-- <img src="https://e.com/a.png"> -->"#,
    "<style>p { color: red }</style>", "<script>document.write('hi')</script>",
  ])
  func bodyWithNothingReadableAfterSanitizingCountsAsNotInFeed(_ html: String) async {
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(ReaderContent(html: html))))
    await loader.open(Self.reference(), cachedContent: nil)
    #expect(loader.state.fallback?.reason == .notInFeed)
  }

  @Test(arguments: [
    "<p>a</p>", "<p>&amp;</p>", "plain text", #"<p title="a>b"></p>x"#,
    #"<img src="https://e.com/a.png">"#, #"<figure><img src="/a.png"></figure>"#,
    #"<video src="v.mp4"></video><p>caption</p>"#,
  ])
  func bodyWithTextOrASurvivingImageCountsAsContent(_ html: String) async {
    let content = ReaderContent(html: html)
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(content)))
    await loader.open(Self.reference(), cachedContent: nil)
    #expect(loader.state == .content(content))
  }

  @Test
  func markupOnlyCachedContentTriggersRefetch() async {
    let fresh = ReaderContent(html: "<p>fresh</p>")
    let fetcher = ScriptedRefetcher(result: .success(fresh))
    let loader = ReaderContentLoader(refetcher: fetcher)
    await loader.open(Self.reference(), cachedContent: ReaderContent(html: "<p></p>"))
    #expect(loader.state == .content(fresh))
    #expect(await fetcher.requests.count == 1)
  }
}

struct OpenOriginalTests {
  @Test
  func iOSAndIPadOSUseSafariViewControllerWithTheItemLink() {
    let url = URL(string: "https://example.com/a?b=1#c")!
    #expect(OpenOriginal.destination(for: url, on: .iOS) == .safariViewController(url))
    #expect(OpenOriginal.destination(for: url, on: .iPadOS) == .safariViewController(url))
  }

  @Test
  func macOSUsesDefaultBrowserWithTheItemLink() {
    let url = URL(string: "http://example.com/a")!
    #expect(OpenOriginal.destination(for: url, on: .macOS) == .defaultBrowser(url))
  }

  @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "mailto:a@b.c", "/relative/path", "https://"])
  func nonWebOrHostlessLinksDoNotResolve(_ raw: String) {
    let url = URL(string: raw)
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: url, on: platform) == nil)
    }
  }

  @Test
  func missingLinkDoesNotResolve() {
    #expect(OpenOriginal.destination(for: nil, on: .iOS) == nil)
  }

  @Test
  func mixedCaseSchemeResolvesWithLowercasedSchemeOnly() {
    let url = URL(string: "HtTpS://Example.com/x?Q=1")!
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: url, on: platform)?.url.absoluteString == "https://Example.com/x?Q=1")
    }
  }

  @Test
  func everyDestinationCarriesTheExactItemLink() {
    let url = URL(string: "https://example.com/é?q=1")!
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: url, on: platform)?.url == url)
    }
  }
}
