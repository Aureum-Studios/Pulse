import Foundation
import TodayComposer

/// Fixed clock for the Today screen tests. Mutable so a test can let time pass between reloads.
final class TestClock: TodayClock, @unchecked Sendable {
  private let lock = NSLock()
  private var current: Date
  init(_ now: Date) { current = now }
  var now: Date { lock.withLock { current } }
  func advance(by seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

private struct LibraryReadFailed: Error {}

/// In-memory `TodayLibraryProviding`: the test edits `inputs`, the model reads them.
final class FakeTodayLibrary: TodayLibraryProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var _inputs: TodayInputs
  private var _failing = false
  private var _reads = 0

  init(_ inputs: TodayInputs = TodayInputs()) { _inputs = inputs }

  var inputs: TodayInputs {
    get { lock.withLock { _inputs } }
    set { lock.withLock { _inputs = newValue } }
  }

  var failing: Bool {
    get { lock.withLock { _failing } }
    set { lock.withLock { _failing = newValue } }
  }

  var reads: Int { lock.withLock { _reads } }

  func todayInputs(now: Date) async throws -> TodayInputs {
    try lock.withLock {
      _reads += 1
      if _failing { throw LibraryReadFailed() }
      return _inputs
    }
  }
}

/// A library whose reads wait until the test releases them, in any order (stale-read tests).
final class GatedTodayLibrary: TodayLibraryProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var waiting: [CheckedContinuation<TodayInputs, any Error>] = []

  var waitingCount: Int { lock.withLock { waiting.count } }

  func todayInputs(now: Date) async throws -> TodayInputs {
    try await withCheckedThrowingContinuation { continuation in
      lock.withLock { waiting.append(continuation) }
    }
  }

  /// Answers the read that started `index`-th among those still waiting.
  func release(_ index: Int, with inputs: TodayInputs) {
    let continuation = lock.withLock { waiting.remove(at: index) }
    continuation.resume(returning: inputs)
  }

  /// Fails the read that started `index`-th among those still waiting.
  func fail(_ index: Int) {
    let continuation = lock.withLock { waiting.remove(at: index) }
    continuation.resume(throwing: LibraryReadFailed())
  }
}

enum Fixture {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  static let feed = TodayFeed(id: "https://a.example/feed", title: "Alpha")

  static func item(_ id: String, minutesAgo: Double, unread: Bool = true, image: String? = nil, seenMinutesAgo: Double? = nil)
    -> TodayItem
  {
    TodayItem(
      id: id, feedID: feed.id, title: "Story \(id)", summary: "About \(id)",
      published: now.addingTimeInterval(-minutesAgo * 60),
      firstSeenAt: now.addingTimeInterval(-(seenMinutesAgo ?? minutesAgo) * 60),
      imageURL: image, isUnread: unread)
  }

  /// One feed with a hero (with image) and three more stories.
  static var stories: TodayInputs {
    TodayInputs(library: TodayLibrarySnapshot(
      feeds: [feed],
      items: [
        item("a", minutesAgo: 5, image: "https://a.example/a.jpg"),
        item("b", minutesAgo: 30),
        item("c", minutesAgo: 300),
        item("d", minutesAgo: 1500),
      ]))
  }

  static var noFeeds: TodayInputs { TodayInputs() }
  static var noItems: TodayInputs { TodayInputs(library: TodayLibrarySnapshot(feeds: [feed])) }
  static var allRead: TodayInputs {
    TodayInputs(library: TodayLibrarySnapshot(feeds: [feed], items: [item("r", minutesAgo: 10, unread: false)]))
  }
}
