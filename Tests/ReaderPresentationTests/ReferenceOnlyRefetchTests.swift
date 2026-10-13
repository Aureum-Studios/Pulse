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
    await loader.open(Self.reference(id: "second"), cachedContent: secondContent)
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
  func cancellingTheCallerDuringRefetchLeavesStateUnchanged() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let task = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested()
    task.cancel()
    await fetcher.finish(with: .failure(CancellationError()))
    await task.value
    #expect(loader.state == .loading(ref))
    #expect(loader.state.fallback == nil)
  }

  @Test
  func cancelledCallerIgnoresALateResultOrUnrelatedError() async {
    struct URLCancelled: Error {}
    for result in [Result<ReaderContent?, any Error>.success(ReaderContent(html: "<p>late</p>")), .failure(URLCancelled()), .success(nil)] {
      let fetcher = GatedRefetcher()
      let loader = ReaderContentLoader(refetcher: fetcher)
      let ref = Self.reference()
      let task = Task { await loader.open(ref, cachedContent: nil) }
      await fetcher.waitUntilRequested()
      task.cancel()
      await fetcher.finish(with: result)
      await task.value
      #expect(loader.state == .loading(ref))
    }
  }

  @Test
  func cancellationErrorFromRefetcherIsNotReportedAsFailure() async {
    let fetcher = GatedRefetcher()
    let loader = ReaderContentLoader(refetcher: fetcher)
    let ref = Self.reference()
    let task = Task { await loader.open(ref, cachedContent: nil) }
    await fetcher.waitUntilRequested()
    await fetcher.finish(with: .failure(CancellationError()))
    await task.value
    #expect(loader.state == .loading(ref))
  }

  @Test(arguments: ["<p></p>", "<div> <br/> </div>", "<p>&nbsp;</p>", "<!-- x --><span></span>"])
  func markupOnlyBodyCountsAsNotInFeed(_ html: String) async {
    let loader = ReaderContentLoader(refetcher: ScriptedRefetcher(result: .success(ReaderContent(html: html))))
    await loader.open(Self.reference(), cachedContent: nil)
    #expect(loader.state.fallback?.reason == .notInFeed)
  }

  @Test(arguments: ["<p>a</p>", "<img src=\"https://e.com/a.png\">", "<figure><video src=\"x.mp4\"></video></figure>", "<p>&amp;</p>"])
  func bodyWithTextOrMediaCountsAsContent(_ html: String) async {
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
  func uppercaseSchemeStillResolves() {
    let url = URL(string: "HTTPS://Example.com/x")!
    #expect(OpenOriginal.destination(for: url, on: .macOS)?.url == url)
  }

  @Test
  func everyDestinationCarriesTheExactItemLink() {
    let url = URL(string: "https://example.com/é?q=1")!
    for platform in ReaderPlatform.allCases {
      #expect(OpenOriginal.destination(for: url, on: platform)?.url == url)
    }
  }
}
