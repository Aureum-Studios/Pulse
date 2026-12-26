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
  /// Header metadata placed above the sanitized body, rendered (and escaped) here by
  /// ``ReaderHeaderRenderer``; callers never pass markup, so no unsanitized HTML can get in.
  public var header: ReaderHeader?
  /// Horizontal swipes on iOS / iPadOS (AUR-50: next / previous item). macOS has none; the app
  /// offers buttons and shortcuts there.
  public var onSwipe: (@MainActor (ReaderSwipe) -> Void)?
  public var onOpenLink: @MainActor (URL, ReaderLinkPolicy.Route) -> Void

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  public init(
    html: String,
    baseURL: URL?,
    textSize: Double = 1.0,
    preferInAppBrowser: Bool = false,
    header: ReaderHeader? = nil,
    onSwipe: (@MainActor (ReaderSwipe) -> Void)? = nil,
    onOpenLink: @escaping @MainActor (URL, ReaderLinkPolicy.Route) -> Void = ReaderWebView.openExternally
  ) {
    self.html = html
    self.baseURL = baseURL
    self.textSize = textSize
    self.preferInAppBrowser = preferInAppBrowser
    self.header = header
    self.onSwipe = onSwipe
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
      body: (header.map(ReaderHeaderRenderer.html) ?? "") + body,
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

    #if canImport(UIKit)
    /// A horizontal-swipe recognizer that runs alongside the web view's own scrolling. A pan judged
    /// on distance and direction when it ends, not a `UISwipeGestureRecognizer`, so a slow or
    /// late-delivered swipe (VoiceOver users, a loaded device) still pages.
    ///
    /// It goes on the container *above* the web view, never on the `WKWebView` itself: WebKit's
    /// deferring gesture recognizers hold back every pan installed on or under the web view until
    /// the web process has handled the touch, so on a busy device a quick swipe there ends before
    /// it is allowed to recognize and never pages. Gestures above the web view are not deferred.
    func addSwipeRecognizers(to container: ReaderWebContainerView) {
      let recognizer = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
      recognizer.delegate = self
      recognizer.cancelsTouchesInView = false
      container.addGestureRecognizer(recognizer)
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
      guard recognizer.state == .ended, let view = recognizer.view else { return }
      let translation = recognizer.translation(in: view)
      guard let swipe = ReaderSwipe(dx: translation.x, dy: translation.y) else { return }
      parent?.onSwipe?(swipe)
    }
    #endif
  }
}

#if canImport(UIKit)
extension ReaderWebView.Coordinator: UIGestureRecognizerDelegate {
  /// Whether the reader pages on swipes (the app passes `onSwipe` only where it does).
  private nonisolated var pagesOnSwipe: Bool {
    MainActor.assumeIsolated { parent?.onSwipe != nil }
  }

  /// No paging handler, no reader pan: the navigation gestures keep their normal behaviour.
  public nonisolated func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    pagesOnSwipe
  }

  /// Runs alongside the web view's own scrolling, but never alongside the left-edge back swipe
  /// (`interactivePopGestureRecognizer`): that swipe goes back, and must not also page to the
  /// previous item (which would re-push it).
  public nonisolated func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    MainActor.assumeIsolated {
      guard let navigation = Self.navigationController(of: gestureRecognizer.view) else { return true }
      return otherGestureRecognizer !== navigation.interactivePopGestureRecognizer
    }
  }

  /// The reader pan waits for the left-edge back swipe to fail, so an edge swipe that goes back
  /// never also ends as a reader page.
  public nonisolated func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    MainActor.assumeIsolated {
      guard let navigation = Self.navigationController(of: gestureRecognizer.view) else { return false }
      return otherGestureRecognizer === navigation.interactivePopGestureRecognizer
    }
  }

  /// iOS 26's navigation controllers pop on a horizontal swipe anywhere in the content
  /// (`interactiveContentPopGestureRecognizer`), which takes a right swipe (previous) away from the
  /// reader and cancels its pan. In the reader that swipe pages; the content pop waits for the
  /// pan to fail, so it never wins there. The edge swipe (`interactivePopGestureRecognizer`) still
  /// goes back. Only while the reader pages: otherwise the content pop is left alone.
  public nonisolated func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    MainActor.assumeIsolated {
      guard #available(iOS 26.0, *), pagesOnSwipe,
        let navigation = Self.navigationController(of: gestureRecognizer.view)
      else { return false }
      return otherGestureRecognizer === navigation.interactiveContentPopGestureRecognizer
    }
  }

  @MainActor private static func navigationController(of view: UIView?) -> UINavigationController? {
    guard let view else { return nil }
    return sequence(first: view as UIResponder, next: \.next)
      .lazy.compactMap { $0 as? UINavigationController }.first
  }
}
#endif

#if canImport(UIKit)
/// Holds the reader's `WKWebView` edge to edge, so the swipe recognizer can sit above it (see
/// ``ReaderWebView/Coordinator/addSwipeRecognizers(to:)``).
public final class ReaderWebContainerView: UIView {
  public let webView: WKWebView

  init(webView: WKWebView) {
    self.webView = webView
    super.init(frame: .zero)
    webView.frame = bounds
    webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(webView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

extension ReaderWebView: UIViewRepresentable {
  public func makeUIView(context: Context) -> ReaderWebContainerView {
    let container = ReaderWebContainerView(webView: Self.makeWebView(navigationDelegate: context.coordinator))
    context.coordinator.addSwipeRecognizers(to: container)
    return container
  }
  public func updateUIView(_ container: ReaderWebContainerView, context: Context) {
    update(container.webView, context: context)
  }
}
#elseif canImport(AppKit)
extension ReaderWebView: NSViewRepresentable {
  public func makeNSView(context: Context) -> WKWebView { Self.makeWebView(navigationDelegate: context.coordinator) }
  public func updateNSView(_ webView: WKWebView, context: Context) { update(webView, context: context) }
}
#endif
#endif
