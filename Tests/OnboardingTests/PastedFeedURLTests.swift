import Foundation
import Testing
@testable import Onboarding

// MARK: - AUR-70: paste-URL validation (scheme allowlist before any request)

struct PastedFeedURLTests {
  private func accepted(_ raw: String) -> String? {
    if case .success(let url) = PastedFeedURL.parse(raw) { return url.absoluteString }
    return nil
  }

  private func rejection(_ raw: String) -> PastedFeedURL.Rejection? {
    if case .failure(let rejection) = PastedFeedURL.parse(raw) { return rejection }
    return nil
  }

  @Test func acceptsHTTPAndHTTPS() {
    #expect(accepted("https://example.com/feed.xml") == "https://example.com/feed.xml")
    #expect(accepted("http://example.com/rss") == "http://example.com/rss")
    #expect(accepted("HTTPS://Example.com/feed") == "HTTPS://Example.com/feed")
  }

  @Test func trimsSurroundingWhitespaceAndNewlines() {
    #expect(accepted("  https://example.com/feed \n") == "https://example.com/feed")
  }

  @Test func bareHostGetsHTTPS() {
    #expect(accepted("example.com") == "https://example.com")
    #expect(accepted("example.com/feed.xml") == "https://example.com/feed.xml")
    #expect(accepted("example.com:8080/feed") == "https://example.com:8080/feed")
  }

  // r1: pin the edges mutation testing found unpinned.

  @Test func whitespaceInsideTheAddressIsMalformed() {
    #expect(rejection("https://example.com/fe ed") == .malformed)
    #expect(rejection("example.com/fe\ted") == .malformed)
  }

  @Test func bareLocalhostGetsHTTPS() {
    #expect(accepted("localhost/rss") == "https://localhost/rss")
    #expect(accepted("LocalHost:8080/rss") == "https://LocalHost:8080/rss")
  }

  @Test func bareHostNeedsATwoLetterTLD() {
    #expect(rejection("a.b") == .malformed)
    #expect(accepted("a.bc") == "https://a.bc")
  }

  @Test func nonASCIIBareHostIsMalformed() {
    #expect(rejection("bücher.de/feed") == .malformed)
  }

  @Test func feedSchemesRewriteLikeOPMLImport() {
    #expect(accepted("feed://example.com/rss") == "http://example.com/rss")
    #expect(accepted("feed:https://example.com/rss") == "https://example.com/rss")
    #expect(accepted("feeds://example.com/rss") == "https://example.com/rss")
  }

  @Test func emptyIsRejected() {
    #expect(rejection("") == .empty)
    #expect(rejection("   \n") == .empty)
  }

  @Test func nonWebSchemesAreRejected() {
    #expect(rejection("file:///etc/passwd") == .unsupportedScheme("file"))
    #expect(rejection("FILE:///private/var/mobile") == .unsupportedScheme("file"))
    #expect(rejection("javascript:alert(1)") == .unsupportedScheme("javascript"))
    #expect(rejection("data:text/xml,<rss/>") == .unsupportedScheme("data"))
    #expect(rejection("ftp://example.com/feed") == .unsupportedScheme("ftp"))
    #expect(rejection("mailto:me@example.com") == .unsupportedScheme("mailto"))
    #expect(rejection("about:blank") == .unsupportedScheme("about"))
  }

  @Test func webSchemeWithoutHostIsMalformed() {
    #expect(rejection("https://") == .malformed)
    #expect(rejection("http:///feed") == .malformed)
    #expect(rejection("https://exa mple.com/feed") == .malformed)
  }

  @Test func textThatIsNotAnAddressIsMalformed() {
    #expect(rejection("hello world") == .malformed)
    #expect(rejection("feed.xml") == .malformed)
  }

  @Test func credentialsInTheAddressAreRejected() {
    // Would be stored and synced with the feed; also the `good.com@evil.com` disguise.
    #expect(rejection("https://user:secret@example.com/feed") == .credentials)
    #expect(rejection("https://example.com@evil.example/feed") == .credentials)
  }

  @Test func rejectionMessagesAreExact() {
    #expect(PastedFeedURL.Rejection.empty.message == "Enter a site or feed address.")
    #expect(PastedFeedURL.Rejection.malformed.message == "That doesn’t look like a web address.")
    #expect(PastedFeedURL.Rejection.unsupportedScheme("file").message == "Only http and https addresses are supported.")
    #expect(PastedFeedURL.Rejection.credentials.message == "Remove the user name and password from the address.")
  }
}
