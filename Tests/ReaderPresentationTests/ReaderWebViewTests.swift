#if canImport(WebKit) && canImport(SwiftUI)
import Foundation
import Testing
import WebKit
@testable import ReaderPresentation

/// Waits for a web view's navigation to finish.
@MainActor
final class LoadWaiter: NSObject, WKNavigationDelegate {
  private var continuation: CheckedContinuation<Bool, Never>?
  private var finished = false

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }

  private func finish(_ didFinish: Bool = true) {
    finished = finished || didFinish
    continuation?.resume(returning: didFinish)
    continuation = nil
  }

  /// Returns false if no navigation finished within `timeout`.
  @discardableResult
  func wait(timeout: Duration = .seconds(10)) async -> Bool {
    if finished { return true }
    let timer = Task { @MainActor [weak self] in
      try? await Task.sleep(for: timeout)
      self?.finish(false)
    }
    defer { timer.cancel() }
    return await withCheckedContinuation { continuation = $0 }
  }
}

@MainActor
@Suite("ReaderWebView (WebKit)")
struct ReaderWebViewTests {
  /// Deliberately raw: no sanitizer and no CSP, so only the configuration can stop the script.
  static let rawCanary = """
    <!DOCTYPE html><html><body><p id="t">before</p>
    <script>document.getElementById('t').textContent = 'ran';</script></body></html>
    """

  func renderedText(_ html: String, configuration: WKWebViewConfiguration) async throws -> String? {
    let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
    let waiter = LoadWaiter()
    webView.navigationDelegate = waiter
    webView.loadHTMLString(html, baseURL: nil)
    #expect(await waiter.wait(), "load did not finish in time")
    // App-injected evaluation still works when page JavaScript is disabled.
    return try await webView.evaluateJavaScript("document.getElementById('t').textContent") as? String
  }

  @Test func configurationDisablesContentJavaScriptAndPersistence() {
    let configuration = ReaderWebView.makeConfiguration()
    #expect(configuration.defaultWebpagePreferences.allowsContentJavaScript == false)
    #expect(configuration.websiteDataStore.isPersistent == false)
  }

  /// r3 (mutant C3): the web view the representable creates must use the reader configuration.
  @Test func makeWebViewUsesReaderConfigurationAndDelegate() {
    let coordinator = ReaderWebView.Coordinator()
    let webView = ReaderWebView.makeWebView(navigationDelegate: coordinator)
    #expect(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript == false)
    #expect(webView.configuration.websiteDataStore.isPersistent == false)
    #expect(webView.navigationDelegate === coordinator)
  }

  @Test func rawScriptDoesNotRunUnderReaderConfiguration() async throws {
    let text = try await renderedText(Self.rawCanary, configuration: ReaderWebView.makeConfiguration())
    #expect(text == "before")
  }

  /// Control: the same canary DOES run with JavaScript on, so the test above can fail.
  @Test func rawScriptRunsWhenJavaScriptIsOn() async throws {
    let configuration = ReaderWebView.makeConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    let text = try await renderedText(Self.rawCanary, configuration: configuration)
    #expect(text == "ran")
  }

  /// r1: with a nil base URL the initial about:blank load was cancelled and the reader was blank.
  /// r3: non-canonical base URLs (WebKit asks for the canonical form) must render too.
  @Test(arguments: [
    nil, "https://example.com/posts/1", "https://example.com", "https://Example.COM/Posts/1",
    "HTTPS://example.com/p", "https://example.com:443/p", "http://example.com/p/../q",
  ])
  func rendersDocument(base: String?) async throws {
    let baseURL = base.flatMap(URL.init(string:))
    let coordinator = ReaderWebView.Coordinator()
    let webView = ReaderWebView.makeWebView(navigationDelegate: coordinator)
    let view = ReaderWebView(html: "<p>Hello reader</p>", baseURL: baseURL)
    coordinator.parent = view
    coordinator.load(view.document, baseURL: baseURL, in: webView)

    var text: String?
    for _ in 0..<100 {
      try await Task.sleep(for: .milliseconds(50))
      if !webView.isLoading, let t = try? await webView.evaluateJavaScript("document.body.innerText") as? String, !t.isEmpty {
        text = t
        break
      }
    }
    #expect(text?.contains("Hello reader") == true, "blank reader for base \(base ?? "nil")")
  }
}
#endif
