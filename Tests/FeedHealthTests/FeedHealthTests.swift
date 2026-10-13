import Foundation
import Testing
@testable import FeedHealth

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let policy = FeedHealthPolicy(
  backoff: FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: 3600),
  bannerThreshold: 3
)

struct FeedHealthTests {
  @Test func tracksConsecutiveFailuresLastErrorAndLastSuccess() {
    var h = FeedHealth()
    h.recordSuccess(at: t0)
    h.recordFailure(.timeout, at: t0 + 10, policy: policy)
    h.recordFailure(.httpStatus(503), at: t0 + 20, policy: policy)
    #expect(h.consecutiveFailures == 2)
    #expect(h.lastErrorClass == .httpStatus(503))
    #expect(h.lastFailureAt == t0 + 20)
    #expect(h.lastSuccessAt == t0)
    #expect(!h.isHealthy)
  }

  @Test func backoffDoublesUpToCeiling() {
    let b = policy.backoff
    #expect((1...8).map { b.delay(afterConsecutiveFailures: $0) } == [60, 120, 240, 480, 960, 1920, 3600, 3600])
    #expect(b.delay(afterConsecutiveFailures: 0) == 0)
    #expect(b.delay(afterConsecutiveFailures: 10_000) == 3600)
  }

  @Test func automaticRefreshWaitsForBackoffButRetryNowDoesNot() {
    var h = FeedHealth()
    #expect(h.isDue(at: t0))
    h.recordFailure(.dns, at: t0, policy: policy)
    h.recordFailure(.dns, at: t0, policy: policy)
    #expect(h.nextAttemptAt == t0 + 120)
    #expect(!h.isDue(at: t0 + 119))
    #expect(h.isDue(at: t0 + 120))
    #expect(h.isDue(at: t0 + 1, userInitiated: true))
  }

  @Test func successResetsStreakAndBackoff() {
    var h = FeedHealth()
    for i in 0..<5 { h.recordFailure(.parse, at: t0 + Double(i), policy: policy) }
    h.recordSuccess(at: t0 + 100)
    #expect(h.consecutiveFailures == 0)
    #expect(h.nextAttemptAt == nil)
    #expect(h.isDue(at: t0 + 100))
    #expect(h.banner(policy: policy) == nil)
    #expect(h.lastSuccessAt == t0 + 100)
    // Next failure starts from the base delay again.
    h.recordFailure(.parse, at: t0 + 200, policy: policy)
    #expect(h.nextAttemptAt == t0 + 260)
  }

  @Test func bannerAppearsAtThresholdWithAllFourActions() {
    var h = FeedHealth()
    h.recordFailure(.tls, at: t0, policy: policy)
    h.recordFailure(.tls, at: t0 + 1, policy: policy)
    #expect(!h.showsBanner(policy: policy))
    #expect(h.banner(policy: policy) == nil)
    h.recordFailure(.tls, at: t0 + 2, policy: policy)
    let banner = try! #require(h.banner(policy: policy))
    #expect(banner.consecutiveFailures == 3)
    #expect(banner.lastErrorClass == .tls)
    #expect(banner.actions == [.retryNow, .openSite, .editURL, .unsubscribe])
  }

  @Test func neverAutoUnsubscribesEvenAfterManyFailures() {
    var h = FeedHealth()
    for i in 0..<10_000 { h.recordFailure(.other, at: t0 + Double(i), policy: policy) }
    // Still scheduled for retry (capped), still shown as a banner the user acts on.
    #expect(h.consecutiveFailures == 10_000)
    #expect(h.nextAttemptAt == t0 + 9_999 + 3600)
    #expect(h.isDue(at: t0 + 9_999 + 3600))
    #expect(h.banner(policy: policy) != nil)
  }

  @Test func roundTripsThroughCodable() throws {
    var h = FeedHealth()
    h.recordSuccess(at: t0)
    h.recordFailure(.httpStatus(404), at: t0 + 5, policy: policy)
    let decoded = try JSONDecoder().decode(FeedHealth.self, from: JSONEncoder().encode(h))
    #expect(decoded == h)
  }
}
