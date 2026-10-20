import Foundation

/// Which finished batches count as "feeds were refreshed" for Settings (story 97).
/// Single switch point; `.default` is pending product sign-off (Osniel).
public enum LastRefreshPolicy: Sendable, Equatable {
  /// At least one feed in the batch refreshed.
  case anySuccess
  /// Every due feed refreshed and at least one did.
  case allSucceeded

  public static let `default`: LastRefreshPolicy = .anySuccess

  public func counts(_ report: RefreshReport) -> Bool {
    switch self {
    case .anySuccess: !report.succeeded.isEmpty
    case .allSucceeded: !report.succeeded.isEmpty && report.failed.isEmpty
    }
  }
}

/// Records "last refreshed" once per post-refresh step whose report isn't cancelled and passes
/// the policy: a completed batch, and a pull's catch-up of the feeds a joined automatic batch
/// skipped for backoff (AUR-71). So one overlap can record twice. That's harmless because each
/// write is a real refresh of feeds that just finished: the catch-up's step runs after the
/// batch's, so its later time is correct, and if the batch itself refreshed nothing the
/// catch-up's write is the only one. Retry Now of a single feed is not a refresh of "feeds", so it
/// never moves the value. Hooked in via `afterRefresh`.
public struct LastRefreshRecorder: RefreshCompletionHandling {
  private let store: any LastRefreshStoring
  private let policy: LastRefreshPolicy
  private let now: @Sendable () -> Date

  public init(
    store: any LastRefreshStoring, policy: LastRefreshPolicy = .default,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.store = store
    self.policy = policy
    self.now = now
  }

  public func refreshDidFinish(_ report: RefreshReport) async {
    if case .retryNow = report.trigger { return }
    guard !report.wasCancelled, policy.counts(report) else { return }
    let at = now()
    store.recordSuccess(at: at, now: at)
  }
}

/// When feeds were last refreshed successfully. Device-local; shown in Settings.
public protocol LastRefreshStoring: Sendable {
  var lastSuccessfulRefresh: Date? { get }
  /// Records a success at `date`. Ignores an out-of-order older `date`, except that a stored
  /// value later than `now` (recorded while the clock ran ahead) is always replaced.
  func recordSuccess(at date: Date, now: Date)
}

enum LastRefreshRule {
  static func shouldReplace(_ stored: Date?, with date: Date, now: Date) -> Bool {
    guard let stored else { return true }
    return date > stored || stored > now
  }
}

public final class InMemoryLastRefreshStore: LastRefreshStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var value: Date?
  public init() {}
  public var lastSuccessfulRefresh: Date? { lock.withLock { value } }
  public func recordSuccess(at date: Date, now: Date) {
    lock.withLock {
      guard LastRefreshRule.shouldReplace(value, with: date, now: now) else { return }
      value = date
    }
  }
}

/// Persists across launches in the given `UserDefaults` (device-local, never synced).
/// No default suite: the app passes `.standard` explicitly.
public final class UserDefaultsLastRefreshStore: LastRefreshStoring, @unchecked Sendable {
  public static let key = "lastSuccessfulRefresh"
  private let defaults: UserDefaults
  private let lock = NSLock()
  public init(defaults: UserDefaults) { self.defaults = defaults }
  public var lastSuccessfulRefresh: Date? { lock.withLock { defaults.object(forKey: Self.key) as? Date } }
  public func recordSuccess(at date: Date, now: Date) {
    lock.withLock {
      let stored = defaults.object(forKey: Self.key) as? Date
      guard LastRefreshRule.shouldReplace(stored, with: date, now: now) else { return }
      defaults.set(date, forKey: Self.key)
    }
  }
}
