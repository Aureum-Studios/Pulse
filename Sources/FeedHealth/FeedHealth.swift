import Foundation

/// Coarse class of the last refresh failure. Mirrors `FeedFetchError`'s cases without
/// associated payloads so it stays small, `Codable`, and free of FeedFetching (which needs
/// CryptoKit/FeedKit); this target therefore builds and tests on Linux too.
public enum FeedFailureClass: Sendable, Equatable, Hashable, Codable {
  case dns
  case tls
  case timeout
  case httpStatus(Int)
  case parse
  case other
}

/// Exponential backoff with a ceiling: delay(n) = min(base * multiplier^(n-1), ceiling)
/// for the n-th consecutive failure (n >= 1). Deterministic (no jitter) so it is testable.
public struct FeedBackoffPolicy: Sendable, Equatable {
  public var baseDelay: TimeInterval
  public var multiplier: Double
  public var ceiling: TimeInterval

  /// Defaults: 15 min, doubling, capped at 24 h.
  public init(baseDelay: TimeInterval = 15 * 60, multiplier: Double = 2, ceiling: TimeInterval = 24 * 60 * 60) {
    precondition(baseDelay >= 0 && multiplier >= 1 && ceiling >= baseDelay)
    self.baseDelay = baseDelay
    self.multiplier = multiplier
    self.ceiling = ceiling
  }

  public func delay(afterConsecutiveFailures failures: Int) -> TimeInterval {
    guard failures > 0 else { return 0 }
    // pow overflows to +inf for huge counts; min() then clamps to the ceiling.
    let raw = baseDelay * pow(multiplier, Double(failures - 1))
    return raw.isFinite ? min(raw, ceiling) : ceiling
  }
}

public struct FeedHealthPolicy: Sendable, Equatable {
  public var backoff: FeedBackoffPolicy
  /// Consecutive failures at which the banner and Following-tile marker appear.
  public var bannerThreshold: Int

  public init(backoff: FeedBackoffPolicy = .init(), bannerThreshold: Int = 3) {
    precondition(bannerThreshold >= 1)
    self.backoff = backoff
    self.bannerThreshold = bannerThreshold
  }

  public static let `default` = FeedHealthPolicy()
}

/// Actions offered by the unhealthy-feed banner. `unsubscribe` is only ever performed by the
/// user tapping it; nothing in FeedHealth unsubscribes a feed, however long it keeps failing.
public enum FeedHealthAction: String, Sendable, Equatable, CaseIterable {
  case retryNow
  case openSite
  case editURL
  case unsubscribe
}

/// What the feed screen banner / Following tile marker shows for an unhealthy feed.
public struct FeedHealthBanner: Sendable, Equatable {
  public var consecutiveFailures: Int
  public var lastErrorClass: FeedFailureClass?
  public var lastSuccessAt: Date?
  public var nextAttemptAt: Date?
  /// Always all four, in display order.
  public var actions: [FeedHealthAction] { FeedHealthAction.allCases }
}

/// Per-feed failure history. Device-local (health does not sync).
public struct FeedHealth: Sendable, Equatable, Codable {
  public private(set) var consecutiveFailures: Int
  public private(set) var lastErrorClass: FeedFailureClass?
  public private(set) var lastFailureAt: Date?
  public private(set) var lastSuccessAt: Date?
  /// Earliest time an automatic refresh should try again; `nil` = due now.
  public private(set) var nextAttemptAt: Date?

  public init() {
    consecutiveFailures = 0
    lastErrorClass = nil
    lastFailureAt = nil
    lastSuccessAt = nil
    nextAttemptAt = nil
  }

  public var isHealthy: Bool { consecutiveFailures == 0 }

  /// Clears the streak and backoff. Keeps `lastErrorClass` / `lastFailureAt` as history.
  public mutating func recordSuccess(at now: Date) {
    consecutiveFailures = 0
    lastSuccessAt = now
    nextAttemptAt = nil
  }

  public mutating func recordFailure(
    _ errorClass: FeedFailureClass,
    at now: Date,
    policy: FeedHealthPolicy = .default
  ) {
    if consecutiveFailures < Int.max { consecutiveFailures += 1 }
    lastErrorClass = errorClass
    lastFailureAt = now
    nextAttemptAt = now.addingTimeInterval(policy.backoff.delay(afterConsecutiveFailures: consecutiveFailures))
  }

  /// Whether an automatic (launch / pull / background) refresh should fetch this feed now.
  /// A user-initiated "Retry now" ignores backoff: pass `userInitiated: true`.
  public func isDue(at now: Date, userInitiated: Bool = false) -> Bool {
    if userInitiated { return true }
    guard let next = nextAttemptAt else { return true }
    return now >= next
  }

  public func showsBanner(policy: FeedHealthPolicy = .default) -> Bool {
    consecutiveFailures >= policy.bannerThreshold
  }

  /// Banner / tile-marker content once past the threshold, else `nil`.
  public func banner(policy: FeedHealthPolicy = .default) -> FeedHealthBanner? {
    guard showsBanner(policy: policy) else { return nil }
    return FeedHealthBanner(
      consecutiveFailures: consecutiveFailures,
      lastErrorClass: lastErrorClass,
      lastSuccessAt: lastSuccessAt,
      nextAttemptAt: nextAttemptAt
    )
  }
}
