import Foundation

/// Coarse class of the last refresh failure. FeedFetching maps its `FeedFetchError` onto this
/// with an exhaustive switch (`FeedFailureClass.init(_: FeedFetchError)`), so a new fetch error
/// case fails to compile until it is classified here. This target stays free of FeedFetching
/// (CryptoKit/FeedKit), so it builds and tests on Linux too.
public enum FeedFailureClass: Sendable, Equatable, Hashable {
  case dns
  case tls
  case timeout
  case httpStatus(Int)
  case parse
  case other
}

extension FeedFailureClass: Codable {
  // Stable on-disk shape: {"kind": "httpStatus", "status": 503}. Unknown kinds (written by a
  // newer app version) decode as `.other` instead of failing the whole record.
  private enum CodingKeys: String, CodingKey { case kind, status }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "dns": self = .dns
    case "tls": self = .tls
    case "timeout": self = .timeout
    case "parse": self = .parse
    case "httpStatus":
      if let status = try? c.decode(Int.self, forKey: .status) {
        self = .httpStatus(status)
      } else {
        self = .other
      }
    default: self = .other
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .dns: try c.encode("dns", forKey: .kind)
    case .tls: try c.encode("tls", forKey: .kind)
    case .timeout: try c.encode("timeout", forKey: .kind)
    case .parse: try c.encode("parse", forKey: .kind)
    case .other: try c.encode("other", forKey: .kind)
    case .httpStatus(let status):
      try c.encode("httpStatus", forKey: .kind)
      try c.encode(status, forKey: .status)
    }
  }
}

/// Exponential backoff with a ceiling: delay(n) = min(base * multiplier^(n-1), ceiling)
/// for the n-th consecutive failure (n >= 1). Deterministic (no jitter) so it is testable.
/// The ceiling must be finite: a failing feed is always retried eventually.
public struct FeedBackoffPolicy: Sendable, Equatable {
  public let baseDelay: TimeInterval
  public let multiplier: Double
  public let ceiling: TimeInterval

  /// Defaults: 15 min, doubling, capped at 24 h. Returns `nil` for non-finite values,
  /// a negative base, a multiplier below 1, or a ceiling below the base.
  public init?(baseDelay: TimeInterval = 15 * 60, multiplier: Double = 2, ceiling: TimeInterval = 24 * 60 * 60) {
    guard baseDelay.isFinite, multiplier.isFinite, ceiling.isFinite,
      baseDelay >= 0, multiplier >= 1, ceiling >= baseDelay
    else { return nil }
    self.baseDelay = baseDelay
    self.multiplier = multiplier
    self.ceiling = ceiling
  }

  public static let `default` = FeedBackoffPolicy()!

  /// Closed form, O(1) for any accepted policy: no per-step loop, no overflow, no NaN.
  public func delay(afterConsecutiveFailures failures: Int) -> TimeInterval {
    guard failures > 0, baseDelay > 0 else { return 0 }
    guard multiplier > 1, ceiling > baseDelay else { return baseDelay }
    // Number of doublings (multiplications) after which the ceiling is reached. Can be +inf
    // when ceiling/base overflows; then the pow branch below clamps instead.
    let stepsToCeiling = (log(ceiling / baseDelay) / log(multiplier)).rounded(.up)
    let exponent = Double(failures - 1)
    if exponent >= stepsToCeiling { return ceiling }
    let raw = baseDelay * pow(multiplier, exponent)
    return raw.isFinite ? min(raw, ceiling) : ceiling
  }
}

public struct FeedHealthPolicy: Sendable, Equatable {
  public let backoff: FeedBackoffPolicy
  /// Consecutive failures at which the banner and Following-tile marker appear.
  public let bannerThreshold: Int

  /// Returns `nil` when `bannerThreshold < 1`.
  public init?(backoff: FeedBackoffPolicy = .default, bannerThreshold: Int = 3) {
    guard bannerThreshold >= 1 else { return nil }
    self.backoff = backoff
    self.bannerThreshold = bannerThreshold
  }

  public static let `default` = FeedHealthPolicy()!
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

/// Per-feed failure history (plain data, device-local; health does not sync).
/// Mutate it only through a ``FeedHealthTracker``, which owns the policy.
public struct FeedHealth: Sendable, Equatable {
  public internal(set) var consecutiveFailures: Int = 0
  public internal(set) var lastErrorClass: FeedFailureClass?
  public internal(set) var lastFailureAt: Date?
  public internal(set) var lastSuccessAt: Date?
  /// Earliest time an automatic refresh should try again; `nil` = due now.
  public internal(set) var nextAttemptAt: Date?

  public init() {}

  public var isHealthy: Bool { consecutiveFailures == 0 }
}

extension FeedHealth: Codable {
  private enum CodingKeys: String, CodingKey {
    case consecutiveFailures, lastErrorClass, lastFailureAt, lastSuccessAt, nextAttemptAt
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    // A corrupt negative count is clamped to 0 rather than trusted.
    consecutiveFailures = max(0, try c.decodeIfPresent(Int.self, forKey: .consecutiveFailures) ?? 0)
    lastErrorClass = try c.decodeIfPresent(FeedFailureClass.self, forKey: .lastErrorClass)
    lastFailureAt = try c.decodeIfPresent(Date.self, forKey: .lastFailureAt)
    lastSuccessAt = try c.decodeIfPresent(Date.self, forKey: .lastSuccessAt)
    nextAttemptAt = try c.decodeIfPresent(Date.self, forKey: .nextAttemptAt)
  }
}

/// Applies one ``FeedHealthPolicy`` to every record, so callers can't disagree on the
/// threshold or backoff. The app should create a single tracker and share it (refresh
/// scheduling, banner and Following tile all read through the same instance); records written
/// under one policy and read under another are not reconciled.
public struct FeedHealthTracker: Sendable, Equatable {
  public let policy: FeedHealthPolicy

  public init(policy: FeedHealthPolicy = .default) {
    self.policy = policy
  }

  /// Clears the streak and backoff. Keeps `lastErrorClass` / `lastFailureAt` as history.
  public func recordSuccess(_ health: inout FeedHealth, at now: Date) {
    health.consecutiveFailures = 0
    health.lastSuccessAt = now
    health.nextAttemptAt = nil
  }

  /// Counts the failure (saturating at `Int.max`) and schedules the next automatic attempt.
  /// Never unsubscribes.
  public func recordFailure(_ health: inout FeedHealth, _ errorClass: FeedFailureClass, at now: Date) {
    if health.consecutiveFailures < Int.max { health.consecutiveFailures += 1 }
    health.lastErrorClass = errorClass
    health.lastFailureAt = now
    health.nextAttemptAt = now.addingTimeInterval(
      policy.backoff.delay(afterConsecutiveFailures: health.consecutiveFailures))
  }

  /// Whether an automatic (launch / pull / background) refresh should fetch this feed now.
  /// A user-initiated "Retry now" ignores backoff. If the clock moved backwards past the last
  /// failure, the schedule can't be trusted, so the feed is due.
  public func isDue(_ health: FeedHealth, at now: Date, userInitiated: Bool = false) -> Bool {
    if userInitiated { return true }
    guard let next = health.nextAttemptAt else { return true }
    if let last = health.lastFailureAt, now < last { return true }
    return now >= next
  }

  public func showsBanner(_ health: FeedHealth) -> Bool {
    health.consecutiveFailures >= policy.bannerThreshold
  }

  /// Banner / tile-marker content once past the threshold, else `nil`.
  public func banner(for health: FeedHealth) -> FeedHealthBanner? {
    guard showsBanner(health) else { return nil }
    return FeedHealthBanner(
      consecutiveFailures: health.consecutiveFailures,
      lastErrorClass: health.lastErrorClass,
      lastSuccessAt: health.lastSuccessAt,
      nextAttemptAt: health.nextAttemptAt
    )
  }
}
