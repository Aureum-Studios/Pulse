import FeedHealth
import Testing
@testable import FeedFetching

// Builds on Apple platforms only (FeedFetching needs CryptoKit/FeedKit).
struct FeedFailureClassMappingTests {
  @Test func dns() { #expect(FeedFailureClass(FeedFetchError.dns("host")) == .dns) }
  @Test func tls() { #expect(FeedFailureClass(FeedFetchError.tls(nil)) == .tls) }
  @Test func timeout() { #expect(FeedFailureClass(FeedFetchError.timeout) == .timeout) }
  @Test func httpStatus() { #expect(FeedFailureClass(FeedFetchError.httpStatus(503)) == .httpStatus(503)) }
  @Test func parse() { #expect(FeedFailureClass(FeedFetchError.parse("bad xml")) == .parse) }
  @Test func other() { #expect(FeedFailureClass(FeedFetchError.other(nil)) == .other) }
}
