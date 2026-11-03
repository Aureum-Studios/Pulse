import Foundation
import Testing
@testable import WidgetBridge

// AUR-55 review r4 (FIX @ 4a5cc92): the leading-zero octet rule (B11, mutant S8), a success
// clearing a URL's backoff and the failure map staying bounded (O12, mutant K4), and the Apple
// redirect delegate applying the request policy (O15). Review r5 (FIX @ 9028078): the bound after
// every failure (T1, M8 / M11), a cap below one (O20, M9), the fetcher's first-URL check (O18) and
// a redirect stub that stops after the redirect (O19).

private let now = Date(timeIntervalSince1970: 1_791_817_200)

struct R5RequestPolicyTests {
  /// B11: a dotted quad with a leading zero is refused, whatever it would mean in octal
  /// (`012` = 10, `010` = 8) or decimal (`12`, `10`), and when it's no valid octal at all (`08`).
  @Test(arguments: ["012.0.0.1", "010.8.8.8", "08.8.8.8"])
  func leadingZeroOctetsAreRefused(_ host: String) {
    #expect(ThumbnailRequestPolicy.sourceURL("https://\(host)/a.jpg") == nil)
    #expect(ThumbnailRequestPolicy.sourceURL("http://\(host)/a.jpg") == nil)
    #expect(ThumbnailRequestPolicy.requestTarget(URL(string: "https://\(host)/a.jpg")) == nil)
    #expect(ThumbnailRequestPolicy.ipv4(host) == nil)
  }

  /// The same addresses written canonically are judged by their range.
  @Test func canonicalFormsAreJudgedByRange() {
    #expect(ThumbnailRequestPolicy.sourceURL("https://12.0.0.1/a.jpg") != nil)
    #expect(ThumbnailRequestPolicy.sourceURL("https://8.8.8.8/a.jpg") != nil)
    #expect(ThumbnailRequestPolicy.sourceURL("https://10.8.8.8/a.jpg") == nil)
  }
}

/// Fails while `isUp` is false.
private final class FlakyHost: @unchecked Sendable {
  private let lock = NSLock()
  private var up = false
  var isUp: Bool {
    get { lock.withLock { up } }
    set { lock.withLock { up = newValue } }
  }
}

struct R5PrefetcherFailureTests {
  /// O12 (K4): a success forgets the URL's failures, so its next failure backs off from the
  /// initial delay again rather than doubling the old count.
  @Test func aSuccessClearsTheBackoff() async throws {
    let host = FlakyHost()
    let fetcher = FakeThumbnailFetcher { url in
      host.isUp ? ThumbnailResponse(data: jpegBody(url), contentType: "image/jpeg") : nil
    }
    let clock = SteppingClock(now)
    let container = temporaryDirectory("R5Backoff")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())
    let prefetcher = ThumbnailPrefetcher(store: store, now: { clock.now })
    let url = URL(string: "https://img.example/a.jpg")!
    let initial = ThumbnailPrefetcher.defaultInitialBackoff

    _ = await prefetcher.fetch([url])  // fails: backs off
    #expect(await prefetcher.failureCount == 1)
    clock.advance(by: initial + 1)
    host.isUp = true
    #expect(await prefetcher.fetch([url])[url] != nil)
    #expect(await prefetcher.failureCount == 0)

    try await prefetcher.prune(keeping: [])  // the file goes; the host goes down again
    host.isUp = false
    _ = await prefetcher.fetch([url])
    #expect(fetcher.requests.count == 3)
    clock.advance(by: initial + 1)  // a doubled backoff (from the old count) would still hold
    _ = await prefetcher.fetch([url])
    #expect(fetcher.requests.count == 4)
  }

  /// O12: the failure map is bounded: the oldest entries go first, and entries long past their
  /// backoff are dropped when a new failure is recorded.
  @Test func theFailureMapIsBounded() async throws {
    let fetcher = FakeThumbnailFetcher { _ in nil }
    let clock = SteppingClock(now)
    let container = temporaryDirectory("R5Bound")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())
    let prefetcher = ThumbnailPrefetcher(store: store, maxFailureEntries: 3, now: { clock.now })
    let urls = (1...5).map { URL(string: "https://dead.example/\($0).jpg")! }

    for (i, url) in urls.enumerated() {
      _ = await prefetcher.fetch([url])
      clock.advance(by: 1)
      #expect(await prefetcher.failureCount == min(i + 1, 3), "after \(i + 1) failures")  // r5 T1
    }
    #expect(await !prefetcher.wantsDownload(urls[4]))  // the newest are kept, still backing off
    #expect(await prefetcher.wantsDownload(urls[0]))  // the oldest was evicted

    clock.advance(by: ThumbnailPrefetcher.defaultMaxBackoff * 2)
    _ = await prefetcher.fetch([URL(string: "https://dead.example/new.jpg")!])
    #expect(await prefetcher.failureCount == 1)  // the long-expired entries were dropped
  }

  /// r5 O20 (M9): a cap below one still remembers the latest failure, so it backs off.
  @Test(arguments: [0, -3])
  func aCapBelowOneStillRemembersOneFailure(_ cap: Int) async throws {
    let fetcher = FakeThumbnailFetcher { _ in nil }
    let container = temporaryDirectory("R6Cap")
    defer { try? FileManager.default.removeItem(at: container) }
    let store = FileThumbnailStore(container: container, fetcher: fetcher, processor: SniffingThumbnailProcessor())
    let prefetcher = ThumbnailPrefetcher(store: store, maxFailureEntries: cap, now: { now })
    let url = URL(string: "https://dead.example/a.jpg")!
    _ = await prefetcher.fetch([url])
    #expect(await prefetcher.failureCount == 1)
    #expect(await !prefetcher.wantsDownload(url))
    _ = await prefetcher.fetch([url])
    #expect(fetcher.requests.count == 1)
  }
}

#if canImport(Darwin)
/// Serves `https://img.example/...` and redirects `/hop?to=<url>` to `<url>`; records every URL
/// it was asked for.
final class RedirectingProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var seen: [String] = []
  static var requested: [String] { lock.withLock { seen } }
  static func reset() { lock.withLock { seen = [] } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let client else { return }
    Self.lock.withLock { Self.seen.append(url.absoluteString) }
    if url.path == "/hop",
      let to = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "to" })?.value,
      let target = URL(string: to)
    {
      let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": to])!
      // As in Apple's CustomHTTPProtocol: report the redirect, then stop this load. URLSession
      // starts a new load for the redirected request if its delegate follows it (r5 O19).
      client.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
      client.urlProtocol(self, didFailWithError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
      return
    }
    let body = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
    let response = HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "image/jpeg", "Content-Length": "\(body.count)"])!
    client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client.urlProtocol(self, didLoad: body)
    client.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

@Suite(.serialized)
struct R5RedirectDelegateTests {
  private func hop(to target: String) -> URL {
    var components = URLComponents(string: "https://img.example/hop")!
    components.queryItems = [URLQueryItem(name: "to", value: target)]
    return components.url!
  }

  /// O15: the production fetcher's task delegate refuses a redirect to a private address; the
  /// private host is never requested.
  @Test func aRedirectToAPrivateAddressIsNotFollowed() async throws {
    RedirectingProtocol.reset()
    let fetcher = URLSessionThumbnailFetcher(protocolClasses: [RedirectingProtocol.self])
    await #expect(throws: (any Error).self) {
      _ = try await fetcher.fetch(hop(to: "http://169.254.169.254/latest/meta-data/"))
    }
    #expect(RedirectingProtocol.requested.compactMap { URL(string: $0)?.host } == ["img.example"])
  }

  /// r5 O18: the fetcher checks the first URL itself; a private one is never requested.
  @Test(arguments: ["http://169.254.169.254/latest/meta-data/", "https://10.0.0.1/a.jpg", "https://localhost/a.jpg"])
  func aPrivateFirstURLIsNeverRequested(_ url: String) async throws {
    RedirectingProtocol.reset()
    let fetcher = URLSessionThumbnailFetcher(protocolClasses: [RedirectingProtocol.self])
    await #expect(throws: URLError(.badURL)) {
      _ = try await fetcher.fetch(URL(string: url)!)
    }
    #expect(RedirectingProtocol.requested.isEmpty)
  }

  /// O15: an allowed redirect is followed, without the credentials it carried.
  @Test func anAllowedRedirectIsFollowedWithoutCredentials() async throws {
    RedirectingProtocol.reset()
    let fetcher = URLSessionThumbnailFetcher(protocolClasses: [RedirectingProtocol.self])
    let response = try await fetcher.fetch(hop(to: "https://u:p@img.example/a.jpg"))
    #expect(response.contentType == "image/jpeg")
    #expect(RedirectingProtocol.requested.count == 2)
    #expect(RedirectingProtocol.requested.last == "https://img.example/a.jpg")
  }
}
#endif
