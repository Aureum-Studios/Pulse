import Foundation
import Testing
import WebLink

struct WebURLPolicyTests {
  @Test(arguments: ["https://x.test/a", "http://x.test", "HTTPS://X.test/i.jpg"])
  func acceptsHTTPAndHTTPSWithHost(_ raw: String) {
    #expect(WebURLPolicy.isWebURL(URL(string: raw)!))
  }

  @Test(arguments: ["https:///i.jpg", "http://:80/x", "ftp://x.test/a", "file:///etc/passwd", "data:image/png;base64,AA", "javascript:alert(1)", "/relative/path"])
  func rejectsNonWebOrHostless(_ raw: String) {
    #expect(!WebURLPolicy.isWebURL(URL(string: raw)!))
  }

  @Test func stringFormTrimsWhitespace() {
    #expect(WebURLPolicy.webURL(from: "  https://x.test/i.jpg\n") == URL(string: "https://x.test/i.jpg"))
  }

  @Test(arguments: [nil, "", "   ", "not a url", "https:///i.jpg"] as [String?])
  func stringFormRejectsUnusable(_ raw: String?) {
    #expect(WebURLPolicy.webURL(from: raw) == nil)
  }
}
