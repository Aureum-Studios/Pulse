import Foundation
import Testing
@testable import FeedHealth

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let policy = FeedHealthPolicy(
  backoff: FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: 3600)!,
  bannerThreshold: 3
)!
private let tracker = FeedHealthTracker(policy: policy)

struct FeedHealthTests {
  @Test func tracksConsecutiveFailuresLastErrorAndLastSuccess() {
    var h = FeedHealth()
    tracker.recordSuccess(&h, at: t0)
    tracker.recordFailure(&h, .timeout, at: t0 + 10)
    tracker.recordFailure(&h, .httpStatus(503), at: t0 + 20)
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
    #expect(b.delay(afterConsecutiveFailures: .max) == 3600)
  }

  @Test func backoffHitsExactCeiling() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 100, multiplier: 2, ceiling: 400))
    #expect((1...4).map { b.delay(afterConsecutiveFailures: $0) } == [100, 200, 400, 400])
  }

  @Test func defaultPolicyIs15MinutesDoublingTo24HoursWithThreshold3() {
    let d = FeedHealthPolicy.default
    #expect(d.bannerThreshold == 3)
    let minutes = (1...9).map { d.backoff.delay(afterConsecutiveFailures: $0) / 60 }
    #expect(minutes == [15, 30, 60, 120, 240, 480, 960, 1440, 1440])
    #expect(FeedHealthTracker().policy == d)
  }

  @Test func zeroBaseDelayAlwaysYieldsZero() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 0, multiplier: 2, ceiling: 3600))
    #expect(b.delay(afterConsecutiveFailures: 1) == 0)
    #expect(b.delay(afterConsecutiveFailures: 5000) == 0)
    #expect(b.delay(afterConsecutiveFailures: .max) == 0)
  }

  @Test func multiplierOfOneIsConstant() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 30, multiplier: 1, ceiling: 3600))
    #expect(b.delay(afterConsecutiveFailures: .max) == 30)
  }

  @Test func rejectsNonFiniteOrInvalidBackoff() {
    #expect(FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: .infinity) == nil)
    #expect(FeedBackoffPolicy(baseDelay: 60, multiplier: .infinity, ceiling: 3600) == nil)
    #expect(FeedBackoffPolicy(baseDelay: 60, multiplier: .nan, ceiling: 3600) == nil)
    #expect(FeedBackoffPolicy(baseDelay: .nan, multiplier: 2, ceiling: 3600) == nil)
    #expect(FeedBackoffPolicy(baseDelay: -1, multiplier: 2, ceiling: 3600) == nil)
    #expect(FeedBackoffPolicy(baseDelay: 60, multiplier: 0.5, ceiling: 3600) == nil)
    #expect(FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: 30) == nil)
    #expect(FeedHealthPolicy(bannerThreshold: 0) == nil)
  }

  @Test func automaticRefreshWaitsForBackoffButRetryNowDoesNot() {
    var h = FeedHealth()
    #expect(tracker.isDue(h, at: t0))
    tracker.recordFailure(&h, .dns, at: t0)
    tracker.recordFailure(&h, .dns, at: t0)
    #expect(h.nextAttemptAt == t0 + 120)
    #expect(!tracker.isDue(h, at: t0 + 119))
    #expect(tracker.isDue(h, at: t0 + 120))
    #expect(tracker.isDue(h, at: t0 + 1, userInitiated: true))
  }

  @Test func clockMovingBackwardsPastLastFailureMakesFeedDue() {
    var h = FeedHealth()
    tracker.recordFailure(&h, .timeout, at: t0)  // next attempt t0 + 60
    #expect(!tracker.isDue(h, at: t0))
    #expect(!tracker.isDue(h, at: t0 + 59))
    #expect(tracker.isDue(h, at: t0 - 0.001))
    #expect(tracker.isDue(h, at: t0 - 3 * 3600))
  }

  /// Review r2 N3: t + 900 crossing a power of two made next - now exceed 900 by rounding,
  /// which the old float comparison misread as clock skew.
  @Test func notDueRightAfterFailureAtRoundingSensitiveTimestamp() {
    let ref = Date(timeIntervalSinceReferenceDate: 261278.27883650953)
    let defaults = FeedHealthTracker()
    var h = FeedHealth()
    defaults.recordFailure(&h, .timeout, at: ref)
    #expect(!defaults.isDue(h, at: ref))
    #expect(defaults.isDue(h, at: ref + 900))
  }

  /// Review r2 N2: a tiny base with a multiplier just above 1 used to loop ~1e10 steps.
  @Test(.timeLimit(.minutes(1)))
  func pathologicalPolicyIsConstantTime() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 1e-300, multiplier: 1.0000001, ceiling: 86_400))
    let start = Date()
    #expect(b.delay(afterConsecutiveFailures: .max) == 86_400)
    #expect(b.delay(afterConsecutiveFailures: 1) == 1e-300)
    let mid = b.delay(afterConsecutiveFailures: 1_000_000)
    #expect(mid > 1e-300 && mid < 86_400)
    #expect(Date().timeIntervalSince(start) < 1)
  }

  @Test func ceilingEqualToBaseIsConstant() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 60, multiplier: 2, ceiling: 60))
    #expect(b.delay(afterConsecutiveFailures: 1) == 60)
    #expect(b.delay(afterConsecutiveFailures: .max) == 60)
  }

  @Test func subnormalBaseDoesNotProduceNaN() throws {
    let b = try #require(FeedBackoffPolicy(baseDelay: 5e-324, multiplier: 2, ceiling: 86_400))
    for n in [1, 2, 100, 2000, Int.max] { #expect(!b.delay(afterConsecutiveFailures: n).isNaN) }
    #expect(b.delay(afterConsecutiveFailures: .max) == 86_400)
  }

  @Test func successResetsStreakAndBackoff() {
    var h = FeedHealth()
    for i in 0..<5 { tracker.recordFailure(&h, .parse, at: t0 + Double(i)) }
    tracker.recordSuccess(&h, at: t0 + 100)
    #expect(h.consecutiveFailures == 0)
    #expect(h.nextAttemptAt == nil)
    #expect(tracker.isDue(h, at: t0 + 100))
    #expect(tracker.banner(for: h) == nil)
    #expect(h.lastSuccessAt == t0 + 100)
    tracker.recordFailure(&h, .parse, at: t0 + 200)
    #expect(h.nextAttemptAt == t0 + 260)
  }

  @Test func bannerAppearsAtThresholdWithAllFourActions() throws {
    var h = FeedHealth()
    tracker.recordFailure(&h, .tls, at: t0)
    tracker.recordFailure(&h, .tls, at: t0 + 1)
    #expect(!tracker.showsBanner(h))
    #expect(tracker.banner(for: h) == nil)
    tracker.recordFailure(&h, .tls, at: t0 + 2)
    let banner = try #require(tracker.banner(for: h))
    #expect(banner.consecutiveFailures == 3)
    #expect(banner.lastErrorClass == .tls)
    #expect(banner.actions == [.retryNow, .openSite, .editURL, .unsubscribe])
  }

  @Test func neverAutoUnsubscribesEvenAfterManyFailures() {
    var h = FeedHealth()
    for i in 0..<10_000 { tracker.recordFailure(&h, .other, at: t0 + Double(i)) }
    #expect(h.consecutiveFailures == 10_000)
    #expect(h.nextAttemptAt == t0 + 9_999 + 3600)
    #expect(tracker.isDue(h, at: t0 + 9_999 + 3600))
    #expect(tracker.banner(for: h) != nil)
  }

  @Test func counterSaturatesAtIntMaxWithoutWrapping() throws {
    let json = #"{"consecutiveFailures": \#(Int.max)}"#
    var h = try JSONDecoder().decode(FeedHealth.self, from: Data(json.utf8))
    tracker.recordFailure(&h, .timeout, at: t0)
    #expect(h.consecutiveFailures == .max)
    #expect(h.nextAttemptAt == t0 + 3600)
    #expect(tracker.showsBanner(h))
  }

  @Test func negativeDecodedCountIsClampedToZero() throws {
    let h = try JSONDecoder().decode(FeedHealth.self, from: Data(#"{"consecutiveFailures": -5}"#.utf8))
    #expect(h.consecutiveFailures == 0)
    #expect(h.isHealthy)
  }

  @Test func roundTripsThroughCodable() throws {
    var h = FeedHealth()
    tracker.recordSuccess(&h, at: t0)
    tracker.recordFailure(&h, .httpStatus(404), at: t0 + 5)
    let decoded = try JSONDecoder().decode(FeedHealth.self, from: JSONEncoder().encode(h))
    #expect(decoded == h)
  }

  @Test(arguments: [FeedFailureClass.dns, .tls, .timeout, .httpStatus(503), .parse, .other])
  func failureClassRoundTrips(_ c: FeedFailureClass) throws {
    #expect(try JSONDecoder().decode(FeedFailureClass.self, from: JSONEncoder().encode(c)) == c)
  }

  @Test func httpStatusUsesStableKeys() throws {
    let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(FeedFailureClass.httpStatus(503))) as? [String: Any]
    #expect(obj?["kind"] as? String == "httpStatus")
    #expect(obj?["status"] as? Int == 503)
  }

  @Test func httpStatusWithoutStatusDecodesAsOther() throws {
    let c = try JSONDecoder().decode(FeedFailureClass.self, from: Data(#"{"kind": "httpStatus"}"#.utf8))
    #expect(c == .other)
  }

  @Test func unknownFailureClassDecodesAsOther() throws {
    let c = try JSONDecoder().decode(FeedFailureClass.self, from: Data(#"{"kind": "quantum"}"#.utf8))
    #expect(c == .other)
  }
}
