import Foundation
import Testing
@testable import ReaderPresentation

@Suite("Sanitizer regressions (AUR-36 r1)")
struct SanitizerRegressionTests {
  let base = URL(string: "https://example.com/posts/1")!

  @Test(arguments: xssCorpus)
  func xssCorpusHasNoDangerousOutput(_ html: String) {
    let out = HTMLSanitizer.sanitize(html, baseURL: base)
    #expect(dangerousMarkers(out).isEmpty, "\(html.debugDescription) -> \(out.debugDescription)")
  }

  @Test func corpusIsNotTriviallyEmptied() {
    // Guard against a sanitizer that passes the corpus by deleting everything.
    #expect(HTMLSanitizer.sanitize(#"<iframe srcdoc="<script>alert(1)</script>"></iframe>after"#, baseURL: base) == "after")
    #expect(HTMLSanitizer.sanitize(#"<style>@import 'x'</style><div>d</div>"#, baseURL: base) == "<div>d</div>")
    #expect(HTMLSanitizer.sanitize(#"<a href="https://ok" onmouseover=alert(1)>x</a>"#, baseURL: base) == #"<a href="https://ok">x</a>"#)
    #expect(dangerousMarkers("<SCRIPT>") == ["<script"])
  }

  @Test func nestedDroppedElementsTrackDepth() {
    #expect(HTMLSanitizer.sanitize("<form><form>a</form>b</form><p>c</p>", baseURL: base) == "<p>c</p>")
    #expect(HTMLSanitizer.sanitize("<object><object></object>x</object>y", baseURL: base) == "y")
    #expect(HTMLSanitizer.sanitize("<svg><g><svg></svg><text>t</text></g></svg><p>z</p>", baseURL: base) == "<p>z</p>")
  }

  @Test func trackerSubdomainsAreDropped() {
    #expect(HTMLSanitizer.sanitize(#"<img src="https://ad.doubleclick.net/x.gif">"#, baseURL: base) == "")
    #expect(HTMLSanitizer.sanitize(#"<img src="https://a.b.stats.wordpress.com/g.gif">"#, baseURL: base) == "")
    // Only true subdomains: a lookalike host is kept.
    #expect(HTMLSanitizer.sanitize(#"<img src="https://notdoubleclick.net/x.png">"#, baseURL: base)
      == #"<img src="https://notdoubleclick.net/x.png" loading="lazy" decoding="async">"#)
  }

  @Test func scriptContentIsRawText() {
    #expect(HTMLSanitizer.sanitize(#"<script>if (a<b) document.write("<p>x</p>")</script><p>ok</p>"#, baseURL: base) == "<p>ok</p>")
    #expect(HTMLSanitizer.sanitize(#"<script>"</p><img src=x>"</script>z"#, baseURL: base) == "z")
    // r2: an opening tag inside script text must not extend or nest the raw-text region.
    #expect(HTMLSanitizer.sanitize(#"<script>x="<script>"</script><p>after</p>"#, baseURL: base) == "<p>after</p>")
    #expect(HTMLSanitizer.sanitize("<script>never closed <p>x</p>", baseURL: base) == "")
  }

  @Test func nilBaseDropsRelativeURLsButKeepsAbsolute() {
    let out = HTMLSanitizer.sanitize(#"<a href="/x">r</a><img src="a.png"><a href="https://ok/">a</a>"#, baseURL: nil)
    #expect(out == #"<a>r</a><a href="https://ok/">a</a>"#)
  }

  @Test func urlInternalSpacesArePreservedNotStripped() {
    #expect(HTMLSanitizer.sanitize(#"<a href=" https://example.com/a b ">sp</a>"#, baseURL: base)
      == #"<a href="https://example.com/a%20b">sp</a>"#)
    #expect(HTMLSanitizer.sanitize("<a href=\"https://exa\tmple.com/p\nq\">t</a>", baseURL: base)
      == #"<a href="https://example.com/pq">t</a>"#)
  }
}

@Suite("Direction and stylesheet regressions (AUR-36 r1)")
struct PresentationRegressionTests {
  @Test(arguments: [
    "<p>&nbsp;مرحبا بالعالم</p>", "<p>&quot;שלום&quot;</p>", "<p>&#1605;&#1585;&#1581;&#1576;&#1575;</p>",
    "<p>&hellip; שלום</p>", "<p>2024 — مرحبا</p>",
  ])
  func characterReferencesAreNotLetters(_ html: String) {
    #expect(TextDirection.detect(in: html) == .rightToLeft)
  }

  @Test func decodedLatinReferenceIsLTR() {
    #expect(TextDirection.detect(in: "<p>&#72;i مرحبا</p>") == .leftToRight)
  }

  @Test func nonFiniteValuesFallBackToDefault() {
    #expect(ReaderStylesheet(textSize: .nan).baseFontSize == 17)
    #expect(ReaderStylesheet(textSize: .infinity).baseFontSize == 17)
    #expect(ReaderStylesheet(dynamicTypeScale: .nan).baseFontSize == 17)
    #expect(!ReaderStylesheet(textSize: .nan, dynamicTypeScale: .nan).css.contains("nan"))
  }

  @Test func dynamicTypeScaleIsClamped() {
    #expect(ReaderStylesheet(dynamicTypeScale: 1e300).baseFontSize == 17 * ReaderStylesheet.dynamicTypeRange.upperBound)
    #expect(ReaderStylesheet(dynamicTypeScale: 1e300).css.contains("font-size: \(Int(17 * ReaderStylesheet.dynamicTypeRange.upperBound))px"))
    // Infinity is non-finite, so it falls back to the default rather than the upper bound.
    #expect(ReaderStylesheet(dynamicTypeScale: .infinity).css.contains("font-size: 17px"))
    #expect(ReaderStylesheet(dynamicTypeScale: 0).baseFontSize == 17 * ReaderStylesheet.dynamicTypeRange.lowerBound)
  }

  @Test func cspBlocksBaseAndFrames() {
    #expect(ReaderDocument.contentSecurityPolicy.contains("base-uri 'none'"))
    #expect(ReaderDocument.contentSecurityPolicy.contains("frame-src 'none'"))
  }
}

@Suite("ReaderNavigationGate")
struct ReaderNavigationGateTests {
  let blank = URL(string: "about:blank")!
  let article = URL(string: "https://example.com/posts/1")!

  @Test func allowsOnlyThePendingDocumentLoad() {
    var gate = ReaderNavigationGate()
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: blank) == .cancel)
    gate.willLoadDocument(baseURL: nil)
    // nil base URL: WebKit asks about about:blank; it must be allowed (r1: it was cancelled).
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: blank) == .allow)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: blank) == .cancel)
  }

  @Test func pendingLoadIsTiedToItsExpectedURL() {
    var gate = ReaderNavigationGate()
    gate.willLoadDocument(baseURL: article)
    // A different URL (e.g. a meta refresh or script redirect) does not consume the pending load.
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: URL(string: "https://evil.example/")!) == .cancel)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: blank) == .cancel)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: article) == .allow)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: article) == .cancel)
  }

  /// r3: WebKit asks for the canonical URL; the gate must match it to the base URL we loaded.
  static let nonCanonicalBases: [(String, String)] = [
    ("https://example.com", "https://example.com/"),
    ("https://Example.COM/Posts/1", "https://example.com/Posts/1"),
    ("HTTPS://example.com/p", "https://example.com/p"),
    ("https://example.com:443/p", "https://example.com/p"),
    ("http://example.com:80/p", "http://example.com/p"),
    ("http://example.com/p/../q", "http://example.com/q"),
    ("https://example.com:8443/p", "https://example.com:8443/p"),
    ("https://example.com/a%20b?x=1#frag", "https://example.com/a%20b?x=1#frag"),
  ]

  @Test(arguments: nonCanonicalBases)
  func canonicalizesBaseURL(_ given: String, _ expected: String) {
    #expect(ReaderNavigationGate.canonical(URL(string: given))?.absoluteString == expected)
  }

  @Test(arguments: nonCanonicalBases)
  func allowsWebKitsCanonicalFormOfThePendingLoad(_ given: String, _ webKitAsks: String) {
    var gate = ReaderNavigationGate()
    gate.willLoadDocument(baseURL: URL(string: given))
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: URL(string: webKitAsks)) == .allow)
  }

  @Test func canonicalNilIsNil() {
    #expect(ReaderNavigationGate.canonical(nil) == nil)
  }

  @Test func linksAreHandedOffEvenWhileALoadIsPending() {
    var gate = ReaderNavigationGate()
    gate.willLoadDocument(baseURL: nil)
    #expect(gate.decide(isLinkActivated: true, isMainFrame: true, url: article) == .handOff)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: false, url: blank) == .cancel)
    #expect(gate.decide(isLinkActivated: false, isMainFrame: true, url: blank) == .allow)
  }
}
