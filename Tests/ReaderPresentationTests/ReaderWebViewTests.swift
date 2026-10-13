#if canImport(WebKit) && canImport(SwiftUI)
import Foundation
import Testing
import WebKit
@testable import ReaderPresentation

@MainActor
@Suite("ReaderWebView (WebKit)")
struct ReaderWebViewTests {
  /// r1: with a nil base URL the initial about:blank load was cancelled and the reader was blank.
  @Test(arguments: [nil, URL(string: "https://example.com/posts/1")])
  func rendersDocument(baseURL: URL?) async throws {
    let coordinator = ReaderWebView.Coordinator()
    let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    webView.navigationDelegate = coordinator
    let view = ReaderWebView(html: "<p>Hello reader</p><script>document.body.innerHTML='x'</script>", baseURL: baseURL)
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
