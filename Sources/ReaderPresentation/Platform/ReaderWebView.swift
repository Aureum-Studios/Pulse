#if canImport(WebKit) && canImport(SwiftUI)
import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// WebKit-based article view used on every platform (AUR-36). Shows the item's own HTML,
/// sanitized and styled with ``ReaderStylesheet``; no full-text extraction.
///
/// JavaScript is disabled; the only navigation allowed is the initial document load. Tapped links
/// go to `onOpenLink` with a ``ReaderLinkPolicy/Route`` (default: open in the system browser;
/// pass a handler to present an in-app browser for `.inAppBrowser`). Images load lazily
/// (`loading="lazy"` added by the sanitizer). Dark mode follows the view's appearance via
/// `prefers-color-scheme`; Dynamic Type changes re-render the document.
public struct ReaderWebView {
  public var html: String
  public var baseURL: URL?
  public var textSize: Double
  public var preferInAppBrowser: Bool
  public var onOpenLink: @MainActor (URL, ReaderLinkPolicy.Route) -> Void

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  public init(
    html: String,
    baseURL: URL?,
    textSize: Double = 1.0,
    preferInAppBrowser: Bool = false,
    onOpenLink: @escaping @MainActor (URL, ReaderLinkPolicy.Route) -> Void = ReaderWebView.openExternally
  ) {
    self.html = html
    self.baseURL = baseURL
    self.textSize = textSize
    self.preferInAppBrowser = preferInAppBrowser
    self.onOpenLink = onOpenLink
  }

  @MainActor public static func openExternally(_ url: URL, _ route: ReaderLinkPolicy.Route) {
    guard route != .ignore else { return }
    #if canImport(UIKit)
    UIApplication.shared.open(url)
    #elseif canImport(AppKit)
    NSWorkspace.shared.open(url)
    #endif
  }

  var document: String {
    let body = HTMLSanitizer.sanitize(html, baseURL: baseURL)
    return ReaderDocument.html(
      body: body,
      baseURL: baseURL,
      direction: TextDirection.detect(in: body),
      stylesheet: ReaderStylesheet(textSize: textSize, dynamicTypeScale: Self.dynamicTypeScale)
    )
  }

  /// Current Dynamic Type multiplier for body text (1.0 at the default size; macOS has none).
  static var dynamicTypeScale: Double {
    #if canImport(UIKit)
    let base = ReaderStylesheet.baseBodySize
    return Double(UIFontMetrics(forTextStyle: .body).scaledValue(for: base)) / base
    #else
    return 1.0
    #endif
  }

  @MainActor public func makeCoordinator() -> Coordinator { Coordinator() }

  /// Reader web view configuration: page JavaScript off, no persistent website data.
  @MainActor static func makeConfiguration() -> WKWebViewConfiguration {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.websiteDataStore = .nonPersistent()
    return configuration
  }

  /// The reader's web view: ``makeConfiguration()`` plus the given navigation delegate.
  @MainActor static func makeWebView(navigationDelegate: any WKNavigationDelegate) -> WKWebView {
    let webView = WKWebView(frame: .zero, configuration: makeConfiguration())
    webView.navigationDelegate = navigationDelegate
    #if canImport(UIKit)
    webView.isOpaque = false
    webView.backgroundColor = .clear
    #endif
    return webView
  }

  @MainActor func update(_ webView: WKWebView, context: Context) {
    context.coordinator.parent = self
    let document = document
    // `dynamicTypeSize` is read so SwiftUI re-renders when it changes.
    _ = dynamicTypeSize
    guard context.coordinator.loadedDocument != document else { return }
    context.coordinator.load(document, baseURL: baseURL, in: webView)
  }

  @MainActor public final class Coordinator: NSObject, WKNavigationDelegate {
    var parent: ReaderWebView?
    var loadedDocument: String?
    private var gate = ReaderNavigationGate()

    /// Loads a reader document, registering it with the gate first so its own navigation
    /// (including `about:blank` when `baseURL` is nil) is allowed.
    func load(_ document: String, baseURL: URL?, in webView: WKWebView) {
      loadedDocument = document
      // One canonical URL for both, so the gate matches the URL WebKit reports (r3).
      let base = ReaderNavigationGate.canonical(baseURL)
      gate.willLoadDocument(baseURL: base)
      webView.loadHTMLString(document, baseURL: base)
    }

    public func webView(
      _ webView: WKWebView,
      decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
      let decision = gate.decide(
        isLinkActivated: navigationAction.navigationType == .linkActivated,
        isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
        url: navigationAction.request.url
      )
      guard decision != .allow else {
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
      guard decision == .handOff, let url = navigationAction.request.url, let parent else { return }
      let route = ReaderLinkPolicy.route(url, preferInApp: parent.preferInAppBrowser)
      if route != .ignore { parent.onOpenLink(url, route) }
    }
  }
}

#if canImport(UIKit)
extension ReaderWebView: UIViewRepresentable {
  public func makeUIView(context: Context) -> WKWebView { Self.makeWebView(navigationDelegate: context.coordinator) }
  public func updateUIView(_ webView: WKWebView, context: Context) { update(webView, context: context) }
}
#elseif canImport(AppKit)
extension ReaderWebView: NSViewRepresentable {
  public func makeNSView(context: Context) -> WKWebView { Self.makeWebView(navigationDelegate: context.coordinator) }
  public func updateNSView(_ webView: WKWebView, context: Context) { update(webView, context: context) }
}
#endif
#endif
