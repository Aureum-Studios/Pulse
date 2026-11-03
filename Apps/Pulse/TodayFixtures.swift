#if DEBUG
  import Foundation
  import Observation
  import TodayComposer
  import TodayPresentation

  /// Debug-only Today fixtures (UI tests, QA; `-PulseTodayFixture <name>`). Release builds don't
  /// read the argument. Today reads an in-memory library instead of the store (nothing is written)
  /// and pull-to-refresh "fetches" the fixture stories.
  ///
  /// - `noFeeds`: no feeds yet.
  /// - `stories`: six stories.
  /// - `loading`: one feed and nothing in it, with the feeds-just-added refresh held running until
  ///   the first pull (like a first-run refresh still fetching).
  /// - `arrivals`: twenty stories; the first time the reader scrolls away from the top, one more
  ///   story ("Arrival") arrives, so the new-stories pill shows (`TodayJourneyTests`).
  /// - `refreshFails`: six stories; the first pull fails for every feed (the banner shows), later
  ///   pulls succeed.
  /// - `someRead`: three unread stories and, newest of all, one read story ("Read story"), for
  ///   Settings → Today "Show only unread".
  ///
  /// `-PulseResetTodaySettings` forgets the stored unread-only choice first (back to on).
  @MainActor
  struct TodayFixture {
    static let argument = "-PulseTodayFixture"
    static let resetSettingsArgument = "-PulseResetTodaySettings"

    let library: any TodayLibraryProviding
    let refresh: @MainActor () async -> TodayRefreshOutcome
    /// Runs on every model the environment makes.
    let attach: @MainActor (TodayScreenModel) -> Void

    /// The fixture `arguments` name, or `nil`.
    static func make(arguments: [String], libraryAdditionsRefresh: TodayRefreshActivity) -> TodayFixture? {
      guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
      switch arguments[index + 1] {
      case "noFeeds": return pullingStories(FixtureTodayLibrary(.noFeeds))
      case "stories": return pullingStories(FixtureTodayLibrary(.stories(count: 6)))
      case "loading":
        let library = FixtureTodayLibrary(.noItems)
        let pulled = FixturePull()
        libraryAdditionsRefresh.track { await pulled.wait() }
        return TodayFixture(
          library: library,
          refresh: {
            library.content = .stories(count: 6)
            pulled.open()
            return .succeeded
          },
          attach: { _ in })
      case "arrivals":
        let library = FixtureTodayLibrary(.stories(count: 20))
        let arrival = FixtureArrival(library: library)
        return TodayFixture(library: library, refresh: { .succeeded }, attach: { arrival.watch($0) })
      case "refreshFails":
        let library = FixtureTodayLibrary(.stories(count: 6))
        var pulls = 0
        return TodayFixture(
          library: library,
          refresh: {
            pulls += 1
            return pulls == 1 ? .failed(failed: 2, attempted: 2) : .succeeded
          },
          attach: { _ in })
      case "someRead":
        return pullingStories(FixtureTodayLibrary(.stories(count: 3, read: 1)))
      default: return nil
      }
    }

    private static func pullingStories(_ library: FixtureTodayLibrary) -> TodayFixture {
      TodayFixture(
        library: library,
        refresh: {
          if case .noFeeds = library.content { library.content = .stories(count: 6) }
          if case .noItems = library.content { library.content = .stories(count: 6) }
          return .succeeded
        },
        attach: { _ in })
    }
  }

  /// Resumes the fixture's held "feeds just added" refresh on the first pull.
  @MainActor
  private final class FixturePull {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false
    func wait() async {
      if isOpen { return }
      await withCheckedContinuation { continuation = $0 }
    }
    func open() {
      isOpen = true
      continuation?.resume()
      continuation = nil
    }
  }

  /// `arrivals`: once the reader has scrolled away from the composed stories, one story arrives
  /// and Today reads again (as after a refresh that stored it).
  @MainActor
  private final class FixtureArrival {
    private let library: FixtureTodayLibrary
    private var arrived = false
    init(library: FixtureTodayLibrary) { self.library = library }

    func watch(_ model: TodayScreenModel) {
      guard !arrived else { return }
      withObservationTracking {
        _ = model.isAtTop
      } onChange: { [weak self, weak model] in
        // Called before the change lands; look once it has.
        Task { @MainActor in
          guard let self, let model else { return }
          self.check(model)
        }
      }
    }

    private func check(_ model: TodayScreenModel) {
      guard !arrived else { return }
      guard !model.isAtTop, case .layout = model.content else { return watch(model) }
      arrived = true
      library.arrive(at: Date())
      Task { await model.reload() }
    }
  }

  /// In-memory Today library for the fixtures. Story dates are fixed when it's made, so a later
  /// read never makes an existing story look newly arrived.
  final class FixtureTodayLibrary: TodayLibraryProviding, @unchecked Sendable {
    enum Content { case noFeeds, noItems, stories(count: Int, read: Int = 0) }
    private let lock = NSLock()
    private var _content: Content
    private var arrivedAt: Date?
    private let base = Date()
    init(_ content: Content) { _content = content }

    var content: Content {
      get { lock.withLock { _content } }
      set { lock.withLock { _content = newValue } }
    }

    /// One more story ("Arrival"), first seen at `date`.
    func arrive(at date: Date) {
      lock.withLock { arrivedAt = date }
    }

    func todayInputs(now: Date) async throws -> TodayInputs {
      let feed = TodayFeed(id: "https://fixture.example/feed", title: "Pulse Fixture")
      let (content, arrivedAt) = lock.withLock { (_content, self.arrivedAt) }
      switch content {
      case .noFeeds: return TodayInputs()
      case .noItems: return TodayInputs(library: TodayLibrarySnapshot(feeds: [feed]))
      case .stories(let count, let read):
        var items = (0..<count).map { index in
          let date = base.addingTimeInterval(Double(-index) * 10 * 60 - 60)
          return TodayItem(
            id: "fixture-\(index)", feedID: feed.id, title: "Fixture story \(index)",
            summary: "A story from the Today fixture.", published: date, firstSeenAt: date,
            imageURL: nil, isUnread: true)
        }
        // Read stories are the newest (hero when shown), so turning unread-only off is visible.
        items += (0..<read).map { index in
          let date = base.addingTimeInterval(Double(-index) - 30)
          return TodayItem(
            id: "fixture-read-\(index)", feedID: feed.id, title: "Read story \(index)",
            summary: "A story you've already read.", published: date, firstSeenAt: date,
            imageURL: nil, isUnread: false)
        }
        if let arrivedAt {
          items.append(
            TodayItem(
              id: "fixture-arrival", feedID: feed.id, title: "Arrival",
              summary: "A story that arrived while you were scrolled down.", published: arrivedAt,
              firstSeenAt: arrivedAt, imageURL: nil, isUnread: true))
        }
        return TodayInputs(library: TodayLibrarySnapshot(feeds: [feed], items: items))
      }
    }
  }
#endif
