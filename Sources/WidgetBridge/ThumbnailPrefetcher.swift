import Foundation

/// Downloads widget thumbnails off the widget update path (AUR-55 r3 B5 / B9 / PQ5).
///
/// - **Bounded:** at most `maxConcurrentDownloads` downloads run at once.
/// - **Shared:** a URL already downloading is joined, never fetched twice at once.
/// - **Deadline:** ``fetch(_:)`` waits at most `deadline` for its URLs. Downloads still running
///   then keep going and are picked up by a later update once stored.
/// - **Failure cache:** a URL whose download fails (or is rejected) isn't tried again until its
///   backoff passes: `initialBackoff`, doubling per consecutive failure up to `maxBackoff`. A dead
///   image host therefore costs one request per backoff window, not one per mark or refresh. A
///   success clears the URL's failures. At most `maxFailureEntries` URLs are remembered (the ones
///   due soonest go first), and an entry `maxBackoff` past its retry time is dropped (r4 O12).
public actor ThumbnailPrefetcher {
  public static let defaultMaxConcurrentDownloads = 3
  public static let defaultDeadline: Duration = .seconds(10)
  public static let defaultInitialBackoff: TimeInterval = 15 * 60
  public static let defaultMaxBackoff: TimeInterval = 24 * 60 * 60
  public static let defaultMaxFailureEntries = 1024

  private struct Failure {
    var count: Int
    var retryAfter: Date
  }

  private let store: any ThumbnailStoring
  private let maxConcurrentDownloads: Int
  private let deadline: Duration
  private let initialBackoff: TimeInterval
  private let maxBackoff: TimeInterval
  private let maxFailureEntries: Int
  private let now: @Sendable () -> Date
  private var inFlight: [URL: Task<String?, Never>] = [:]
  private var failures: [URL: Failure] = [:]
  private var activeDownloads = 0
  private var slotWaiters: [CheckedContinuation<Void, Never>] = []

  public init(
    store: any ThumbnailStoring,
    maxConcurrentDownloads: Int = ThumbnailPrefetcher.defaultMaxConcurrentDownloads,
    deadline: Duration = ThumbnailPrefetcher.defaultDeadline,
    initialBackoff: TimeInterval = ThumbnailPrefetcher.defaultInitialBackoff,
    maxBackoff: TimeInterval = ThumbnailPrefetcher.defaultMaxBackoff,
    maxFailureEntries: Int = ThumbnailPrefetcher.defaultMaxFailureEntries,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.store = store
    self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
    self.deadline = deadline
    self.initialBackoff = initialBackoff
    self.maxBackoff = maxBackoff
    self.maxFailureEntries = max(1, maxFailureEntries)
    self.now = now
  }

  /// No thumbnails: every card stays text-only.
  public static func none() -> ThumbnailPrefetcher { ThumbnailPrefetcher(store: NoThumbnailStore()) }

  /// File names of the `urls` already stored. No network.
  public func storedNames(for urls: [URL]) -> [URL: String] {
    var names: [URL: String] = [:]
    for url in urls where names[url] == nil {
      if let name = store.storedThumbnail(for: url) { names[url] = name }
    }
    return names
  }

  /// Whether ``fetch(_:)`` would download `url` now: not stored, and not backing off.
  public func wantsDownload(_ url: URL) -> Bool {
    store.storedThumbnail(for: url) == nil && !isBackingOff(url)
  }

  /// Starts (or joins) the downloads of the `urls` that are missing and not backing off, waits for
  /// them up to the deadline, and returns the file names of the `urls` now stored.
  @discardableResult
  public func fetch(_ urls: [URL]) async -> [URL: String] {
    var tasks: [Task<String?, Never>] = []
    var seen = Set<URL>()
    for url in urls where seen.insert(url).inserted && wantsDownload(url) {
      tasks.append(inFlight[url] ?? start(url))
    }
    if !tasks.isEmpty { await Self.waitForAll(tasks, upTo: deadline) }
    return storedNames(for: urls)
  }

  public func fileNames(for urls: [URL]) -> Set<String> { Set(urls.map(store.fileName)) }

  public func prune(keeping names: Set<String>) throws { try store.prune(keeping: names) }

  /// Test seam: downloads currently running or queued.
  var inFlightCount: Int { inFlight.count }
  /// Test seam: URLs remembered as failed.
  var failureCount: Int { failures.count }

  private func isBackingOff(_ url: URL) -> Bool {
    guard let failure = failures[url] else { return false }
    return now() < failure.retryAfter
  }

  private func start(_ url: URL) -> Task<String?, Never> {
    let store = store
    let task = Task {
      await acquireSlot()
      let name = await store.thumbnail(for: url)
      finished(url, name: name)
      return name
    }
    inFlight[url] = task
    return task
  }

  private func finished(_ url: URL, name: String?) {
    inFlight[url] = nil
    releaseSlot()
    if name != nil {
      failures[url] = nil
    } else {
      let count = (failures[url]?.count ?? 0) + 1
      let delay = min(maxBackoff, initialBackoff * pow(2, Double(count - 1)))
      failures[url] = Failure(count: count, retryAfter: now().addingTimeInterval(delay))
      trimFailures()
    }
  }

  /// Drops entries long past their retry time, then the ones due soonest beyond the cap.
  private func trimFailures() {
    let stale = now().addingTimeInterval(-maxBackoff)
    failures = failures.filter { $0.value.retryAfter > stale }
    guard failures.count > maxFailureEntries else { return }
    let evicted = failures.sorted { $0.value.retryAfter < $1.value.retryAfter }.prefix(failures.count - maxFailureEntries)
    for (url, _) in evicted { failures[url] = nil }
  }

  private func acquireSlot() async {
    if activeDownloads < maxConcurrentDownloads {
      activeDownloads += 1
      return
    }
    await withCheckedContinuation { slotWaiters.append($0) }  // the releaser hands its slot over
  }

  private func releaseSlot() {
    if slotWaiters.isEmpty {
      activeDownloads -= 1
    } else {
      slotWaiters.removeFirst().resume()
    }
  }

  /// Returns when every task has finished or `deadline` has passed, whichever is first. Doesn't
  /// cancel the tasks.
  private static func waitForAll(_ tasks: [Task<String?, Never>], upTo deadline: Duration) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let once = ResumeOnce(continuation)
      let timer = Task {
        try? await Task.sleep(for: deadline)
        once.resume()
      }
      Task {
        for task in tasks { _ = await task.value }
        timer.cancel()
        once.resume()
      }
    }
  }
}

private final class ResumeOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Never>?

  init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

  func resume() {
    let pending = lock.withLock {
      defer { continuation = nil }
      return continuation
    }
    pending?.resume()
  }
}
