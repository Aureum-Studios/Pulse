import FeedHealth
import Foundation

/// What asked for a refresh (stories 92–95). Automatic triggers respect FeedHealth backoff;
/// user-initiated ones (`pullToRefresh`, and `retryNow` from the banner button, which refreshes
/// just that feed) ignore it. See `isUserInitiated`.
public enum RefreshTrigger: Sendable, Equatable {
  case launch
  case pullToRefresh
  /// iOS/iPadOS `BGAppRefreshTask`, or macOS `NSBackgroundActivityScheduler`.
  case backgroundTask
  /// macOS in-app timer while a window is open.
  case macTimer
  case retryNow(feedID: String)
  /// First-run onboarding finished with new feeds (AUR-74). Automatic: FeedHealth backoff applies
  /// (a new feed has no history, so it's due). It `catchesUpLibraryAdditions`.
  case firstRunFinished

  /// The user asked for this refresh, so FeedHealth backoff doesn't apply (AUR-71):
  /// `FeedHealthTracker.isDue(_:at:userInitiated:)` decides.
  public var isUserInitiated: Bool {
    switch self {
    case .pullToRefresh, .retryNow: true
    case .launch, .backgroundTask, .macTimer, .firstRunFinished: false
    }
  }

  /// After sharing a batch, this caller also fetches the library's feeds that batch didn't cover
  /// (added after it read the feed list), so feeds added just before the trigger are refreshed
  /// even when it joined a batch already running (AUR-74).
  public var catchesUpLibraryAdditions: Bool {
    switch self {
    case .firstRunFinished: true
    case .launch, .pullToRefresh, .backgroundTask, .macTimer, .retryNow: false
    }
  }
}

/// The minimum the coordinator needs to know about a subscribed feed.
public struct RefreshFeed: Sendable, Equatable, Hashable {
  public let id: String
  public let url: URL
  public init(id: String, url: URL) {
    self.id = id
    self.url = url
  }
}

/// Fetches, parses and persists one feed. The app conforms this over `FeedFetchingClient` +
/// SyncStore; tests use a fake. Throwing marks only this feed as failed.
public protocol FeedRefreshing: Sendable {
  func refresh(_ feed: RefreshFeed) async throws
}

/// Runs once after refresh results are written (AUR-38): retention maintenance, the optional
/// unread badge and the widget hand-off. Called once per finished batch (overlapping triggers
/// share one call; the report carries the trigger that started the batch) and once per Retry
/// Now fetch that the Retry Now owns (one that joined the batch's in-flight fetch leaves it to
/// the batch; a batch that later joins a Retry Now's fetch also runs it, so that feed can see the
/// step twice). A pull that joins an automatic batch which skipped feeds for backoff catches them
/// up and, if it owns at least one of those fetches, calls it a second time with its own report
/// (trigger `.pullToRefresh`, only the caught-up feeds) (AUR-71). A fetch's starter owns its step;
/// if the starter is cancelled while others still wait, exactly one waiter that gets the result
/// inherits it (AUR-75; which one depends on scheduling), e.g. a Retry Now that joined a
/// cancelled batch's fetch. A `.firstRunFinished` caller likewise calls it once more with its own
/// report (only the library additions it caught up after sharing a batch) if it owns at least one
/// of those fetches (AUR-74). A cancelled
/// refresh (e.g. an expiring background task) still calls it if at least one feed was written
/// (`wasCancelled` is then true); one that wrote nothing doesn't. Local only: nothing here is a
/// push.
public protocol RefreshCompletionHandling: Sendable {
  func refreshDidFinish(_ report: RefreshReport) async
}

/// Device-local FeedHealth persistence (health does not sync).
public protocol RefreshHealthStoring: Sendable {
  func health(for feedID: String) -> FeedHealth
  func setHealth(_ health: FeedHealth, for feedID: String)
}

/// Thread-safe in-memory store; fine for previews and until persistence lands.
public final class InMemoryRefreshHealthStore: RefreshHealthStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var records: [String: FeedHealth] = [:]
  public init() {}
  public func health(for feedID: String) -> FeedHealth {
    lock.withLock { records[feedID] ?? FeedHealth() }
  }
  public func setHealth(_ health: FeedHealth, for feedID: String) {
    lock.withLock { records[feedID] = health }
  }
}

/// Outcome of one batch. Failures are per feed; the batch itself never throws.
public struct RefreshReport: Sendable, Equatable {
  public var trigger: RefreshTrigger
  public var succeeded: Set<String> = []
  public var failed: [String: FeedFailureClass] = [:]
  public var skippedForBackoff: Set<String> = []
  /// Cancelled (e.g. background task expired) before every due feed finished.
  public var wasCancelled = false

  public init(trigger: RefreshTrigger) { self.trigger = trigger }

}

/// User-selectable refresh interval. It is only a *request* to the OS: on iOS it becomes
/// `BGAppRefreshTaskRequest.earliestBeginDate` (the system decides when, if ever, to run);
/// on macOS it drives the in-app timer and the background-activity scheduler's interval.
public enum RefreshInterval: String, Sendable, CaseIterable, Codable {
  case every15Minutes, every30Minutes, hourly, every4Hours, manualOnly

  public var seconds: TimeInterval? {
    switch self {
    case .every15Minutes: 15 * 60
    case .every30Minutes: 30 * 60
    case .hourly: 60 * 60
    case .every4Hours: 4 * 60 * 60
    case .manualOnly: nil
    }
  }

  public func earliestBeginDate(after now: Date) -> Date? {
    seconds.map { now.addingTimeInterval($0) }
  }

  /// Whole seconds, as stored in the synced Settings row; 0 means manual only.
  public var storedSeconds: Int { seconds.map { Int($0) } ?? 0 }

  /// The interval for a synced Settings value. Zero or less is manual only; a value no case
  /// matches (another app version) snaps to the nearest choice, the longer one on a tie.
  public init(storedSeconds: Int) {
    guard storedSeconds > 0 else {
      self = .manualOnly
      return
    }
    let timed = Self.allCases.filter { $0.seconds != nil }
    self = timed.reduce(timed[0]) { best, candidate in
      let bestDistance = abs(best.storedSeconds - storedSeconds)
      let distance = abs(candidate.storedSeconds - storedSeconds)
      return distance < bestDistance || (distance == bestDistance && candidate.storedSeconds > best.storedSeconds)
        ? candidate : best
    }
  }
}
