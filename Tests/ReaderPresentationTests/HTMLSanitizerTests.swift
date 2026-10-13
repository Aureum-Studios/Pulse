import Foundation
import Testing
@testable import ReaderPresentation

@Suite("HTMLSanitizer")
struct HTMLSanitizerTests {
  let base = URL(string: "https://example.com/posts/1")!

  func clean(_ html: String) -> String {
    HTMLSanitizer.sanitize(html, baseURL: base)
  }

  @Test func stripsScriptsAndTheirContent() {
    let out = clean("<p>Hi</p><script>alert('x')</script><SCRIPT src=a.js></SCRIPT>")
    #expect(out == "<p>Hi</p>")
  }

  @Test func stripsStyleIframeObjectEmbedAndNoscript() {
    let out = clean(
      "<style>p{}</style><iframe src=x>f</iframe><object>o</object><embed src=e><noscript>n</noscript><p>ok</p>")
    #expect(out == "<p>ok</p>")
  }

  @Test func stripsFormsAndControls() {
    let out = clean("<form action=/x><input name=a><button>Go</button><select><option>1</option></select><textarea>t</textarea></form><p>after</p>")
    #expect(out == "<p>after</p>")
  }

  @Test func stripsEventHandlersStyleAndUnknownAttributes() {
    let out = clean(#"<p onclick="evil()" style="color:red" class="x" id="y" data-foo="1">t</p>"#)
    #expect(out == "<p>t</p>")
  }

  @Test func neutralizesJavascriptAndDataLinks() {
    #expect(clean(#"<a href="javascript:alert(1)">x</a>"#) == "<a>x</a>")
    #expect(clean(#"<a href=" JaVaScRiPt:alert(1)">x</a>"#) == "<a>x</a>")
    #expect(clean(#"<a href="data:text/html,hi">x</a>"#) == "<a>x</a>")
    #expect(clean(#"<a href="java&#x09;script:alert(1)">x</a>"#) == "<a>x</a>")
  }

  @Test func keepsLinksResolvedAgainstBase() {
    let out = clean(#"<a href="/about" target="_self">About</a> <a href="mailto:a@b.c">m</a>"#)
    #expect(out == #"<a href="https://example.com/about">About</a> <a href="mailto:a@b.c">m</a>"#)
  }

  @Test func keepsStructure() {
    let html = "<h2>T</h2><blockquote><p>a<br>b</p></blockquote><ul><li><em>x</em></li></ul><pre><code>c</code></pre><table><tr><td>1</td></tr></table>"
    #expect(clean(html) == html)
  }

  @Test func unwrapsUnknownElementsButKeepsText() {
    #expect(clean("<custom-el><span>text</span></custom-el>") == "<span>text</span>")
  }

  @Test func keepsImagesResolvedAndLazy() {
    let out = clean(#"<img src="a.png" alt="A &amp; B" width="10" onerror="x()">"#)
    #expect(out == #"<img src="https://example.com/posts/a.png" alt="A &amp; B" width="10" loading="lazy" decoding="async">"#)
  }

  @Test func promotesLazyLoaderDataSrc() {
    let out = clean(#"<img src="data:image/gif;base64,R0lGOD" data-src="/real.jpg">"#)
    #expect(out == #"<img src="https://example.com/real.jpg" loading="lazy" decoding="async">"#)
  }

  @Test func dropsImagesWithoutSafeSource() {
    #expect(clean(#"<img src="javascript:x">"#) == "")
  }

  @Test func dropsTrackingPixels() {
    #expect(clean(#"<p>a<img src="https://t.co/p.gif" width="1" height="1"></p>"#) == "<p>a</p>")
    #expect(clean(#"<img src="https://feeds.feedburner.com/~r/x/~4/abc">"#) == "")
  }

  @Test func dropsCommentsAndKeepsEscapedText() {
    #expect(clean("<!-- c --><p>1 &lt; 2</p>") == "<p>1 &lt; 2</p>")
  }

  @Test func escapesStrayAngleBracketsInAttributes() {
    let out = clean(#"<img src="x.png" alt='"><script>'>"#)
    #expect(out == #"<img src="https://example.com/posts/x.png" alt="&quot;&gt;&lt;script&gt;" loading="lazy" decoding="async">"#)
  }

  @Test func keepsDirAttributeForRTLContent() {
    #expect(clean(#"<p dir="rtl" lang="ar">مرحبا</p>"#) == #"<p dir="rtl" lang="ar">مرحبا</p>"#)
    #expect(clean(#"<p dir="evil">x</p>"#) == "<p>x</p>")
  }
}

@Suite("ReaderStylesheet")
struct ReaderStylesheetTests {
  @Test func scalesFontWithTextSizeAndDynamicType() {
    let css = ReaderStylesheet(textSize: 1.25, dynamicTypeScale: 1.2).css
    #expect(css.contains("font-size: 25.5px"))  // 17 * 1.25 * 1.2
    #expect(css.contains("-apple-system-body"))
  }

  @Test func clampsTextSize() {
    #expect(ReaderStylesheet(textSize: 100, dynamicTypeScale: 1).baseFontSize == 17 * 3)
  }

  @Test func supportsDarkMode() {
    let css = ReaderStylesheet().css
    #expect(css.contains("color-scheme: light dark"))
    #expect(css.contains("@media (prefers-color-scheme: dark)"))
  }

  @Test func documentCarriesDirectionAndCSP() {
    let doc = ReaderDocument.html(body: "<p>x</p>", baseURL: nil, direction: .rightToLeft, stylesheet: ReaderStylesheet())
    #expect(doc.contains(#"<html dir="rtl">"#))
    #expect(doc.contains("script-src 'none'"))
    #expect(doc.contains("<p>x</p>"))
  }

  @Test func detectsRTLFromContent() {
    #expect(TextDirection.detect(in: "<p>שלום עולם</p>") == .rightToLeft)
    #expect(TextDirection.detect(in: "<p>Hello مرحبا</p>") == .leftToRight)
    #expect(TextDirection.detect(in: "<p>123</p>") == .auto)
  }

  @Test func routesLinks() {
    #expect(ReaderLinkPolicy.route(URL(string: "https://a.com")!, preferInApp: true) == .inAppBrowser)
    #expect(ReaderLinkPolicy.route(URL(string: "https://a.com")!, preferInApp: false) == .external)
    #expect(ReaderLinkPolicy.route(URL(string: "mailto:a@b.c")!, preferInApp: true) == .external)
    #expect(ReaderLinkPolicy.route(URL(string: "javascript:x")!, preferInApp: true) == .ignore)
  }
}
