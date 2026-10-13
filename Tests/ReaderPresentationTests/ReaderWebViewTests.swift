#if canImport(WebKit) && canImport(SwiftUI)
import Foundation
import Testing
import WebKit
@testable import ReaderPresentation

/// Waits for a web view's navigation to finish.
@MainActor
final class LoadWaiter: NSObject, WKNavigationDelegate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var finished = false

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }

  private func finish() {
    finished = true
    continuation?.resume()
    continuation = nil
  }

  func wait() async {
    if finished { return }
    await withCheckedContinuation { continuation = $0 }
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
    await waiter.wait()
    // App-injected evaluation still works when page JavaScript is disabled.
    return try await webView.evaluateJavaScript("document.getElementById('t').textContent") as? String
  }

  @Test func configurationDisablesContentJavaScriptAndPersistence() {
    let configuration = ReaderWebView.makeConfiguration()
    #expect(configuration.defaultWebpagePreferences.allowsContentJavaScript == false)
    #expect(configuration.websiteDataStore.isPersistent == false)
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
  @Test(arguments: [nil, URL(string: "https://example.com/posts/1")])
  func rendersDocument(baseURL: URL?) async throws {
    let coordinator = ReaderWebView.Coordinator()
    let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: ReaderWebView.makeConfiguration())
    webView.navigationDelegate = coordinator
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
    #expect(text?.contains("Hello reader") == true)
  }
}
#endif
