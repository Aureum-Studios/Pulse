import Foundation
import Testing
@testable import ReaderPresentation

/// The one http(s)-plus-host rule, and proof that every reader caller applies it the same way.
struct ReaderWebLinkTests {
  @Test(arguments: [
    ("https://example.com/a?b=1", true),
    ("HTTP://Example.com", true),
    ("https://", false),
    ("https:", false),
    ("http:///path", false),
    ("https:foo", false),
    ("ftp://example.com/x", false),
    ("javascript:alert(1)", false),
    ("file:///etc/passwd", false),
    ("mailto:a@b.c", false),
  ])
  func webLinkRuleIsSharedByOpenOriginalLinkPolicyAndSanitizer(_ raw: String, _ isWeb: Bool) throws {
    let url = try #require(URL(string: raw))
    #expect(ReaderWebLink.isWebURL(url) == isWeb)
    // Open Original: only web links resolve.
    #expect((OpenOriginal.destination(for: url, on: .iOS) != nil) == isWeb)
    // Tapped links: a web link opens in a browser; a hostless http(s) one is ignored.
    let scheme = url.scheme?.lowercased()
    if scheme == "http" || scheme == "https" {
      #expect((ReaderLinkPolicy.route(url, preferInApp: true) == .inAppBrowser) == isWeb)
      // Sanitizer: a hostless http(s) href/src is dropped (no base URL to resolve against).
      #expect((HTMLSanitizer.safeURL(raw, baseURL: nil, schemes: HTMLSanitizer.imageSchemes) != nil) == isWeb)
    }
  }
}
