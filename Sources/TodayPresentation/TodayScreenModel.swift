import Foundation
import Observation
import TodayComposer

#if canImport(os)
  import os
#endif

/// The Today screen (AUR-48): reads the library through ``TodayLibraryProviding`` (SyncStore in the
/// app, the same reader as the widget, AUR-55), composes it with ``TodayComposer`` and keeps it in a
/// ``TodayScrollSession``, so the screen renders `session.displayed` and new stories wait behind the
/// pill while the reader is scrolled down (AUR-31).
///
/// Read-only: marking read / hiding / mark-all-read belong to `LibraryMutations` (AUR-55), not to
/// Today (not in AUR-48's scope); this model never writes the library.
@MainActor
@Observable
public final class TodayScreenModel {
  /// What the screen shows.
  public enum Content: Equatable, Sendable {
    /// Nothing read yet, or the refresh of feeds just added (first run, AUR-74, or Add Feeds) is
    /// still fetching and nothing arrived.
    case loading
    case empty(TodayEmptyContent)
    /// Hero and sections: `session.displayed`.
    case layout(TodayLayout)
    /// The first read failed. Try Again reads again; refreshing does too.
    case failed
  }

  public private(set) var session: TodayScrollSession?
  private var lastReadFailed = false

  /// The failed-refresh banner (PQ2): set by a pull where some or every feed failed, cleared by the
  /// next successful one; a cancelled pull leaves it as it is.
  public private(set) var refreshProblem: TodayRefreshProblem?

  /// Today's unread-only setting (PQ1): composes with `TodaySettings.includeRead = !unreadOnly`.
  /// The stored value is ``TodayUnreadOnlySetting``; the screen passes changes in with
  /// ``setUnreadOnly(_:)``.
  public private(set) var unreadOnly: Bool
  /// The next applied read starts a new session: a settings change shows at once, even scrolled down.
  @ObservationIgnored private var restartSession = false

  /// Whether the list is scrolled to its top. Returning there shows the stories held back.
  public var isAtTop = true {
    didSet {
      if isAtTop && !oldValue { session?.didReturnToTop() }
    }
  }

  @ObservationIgnored private let library: any TodayLibraryProviding
  @ObservationIgnored private let clock: any TodayClock
  @ObservationIgnored private let calendar: Calendar
  @ObservationIgnored private let refresh: @MainActor () async -> TodayRefreshOutcome
  /// Bumped by every read; each read keeps the value it started with.
  @ObservationIgnored private var generation = 0
  /// Bumped by every pull; a pull that finishes after a later one started leaves the banner alone.
  @ObservationIgnored private var pullSequence = 0
  /// The generation of the read whose result is on screen (0: none yet).
  @ObservationIgnored private var appliedGeneration = 0
  public let libraryAdditionsRefresh: TodayRefreshActivity

  /// - Parameters:
  ///   - libraryAdditionsRefresh: the refresh of feeds just added, by first run (AUR-74) or by
  ///     Today's Add Feeds; Today shows loading while it runs and there is nothing to show yet.
  ///   - unreadOnly: the stored ``TodayUnreadOnlySetting`` at launch.
  ///   - refresh: one user-initiated refresh (`RefreshCoordinator` `.pullToRefresh` in the app) and
  ///     what it did.
  public init(
    library: any TodayLibraryProviding, clock: any TodayClock = SystemTodayClock(), calendar: Calendar = .current,
    libraryAdditionsRefresh: TodayRefreshActivity, unreadOnly: Bool = TodayUnreadOnlySetting.defaultValue,
    refresh: @escaping @MainActor () async -> TodayRefreshOutcome
  ) {
    self.unreadOnly = unreadOnly
    self.library = library
    self.clock = clock
    self.calendar = calendar
    self.libraryAdditionsRefresh = libraryAdditionsRefresh
    self.refresh = refresh
  }

  public var content: Content {
    guard let session else { return lastReadFailed ? .failed : .loading }
    let displayed = session.displayed
    guard let emptyState = displayed.emptyState else { return .layout(displayed) }
    if libraryAdditionsRefresh.isRunning { return .loading }
    return .empty(TodayEmptyContent(emptyState))
  }

  /// Shown under the loading state.
  public var loadingHint: String { TodayCopy.refreshHint }

  /// The pill: stories that arrived while the reader was scrolled down.
  public var newStories: TodayNewStoriesAffordance? { session?.newStories }

  /// Reads the library and composes Today again. A read older than the one on screen is dropped;
  /// an older read still applies when no newer one has (e.g. the newer one failed). A failure shows
  /// only for the newest read, and only while nothing is on screen yet.
  public func reload() async {
    generation += 1
    let current = generation
    let now = clock.now
    let inputs: TodayInputs
    do {
      inputs = try await library.todayInputs(now: now)
    } catch {
      Self.logReadFailure(error, generation: current, newest: generation)
      // Keep whatever is on screen; with nothing yet, offer Try Again.
      if current == generation { lastReadFailed = true }
      return
    }
    guard current > appliedGeneration else { return }
    appliedGeneration = current
    lastReadFailed = false
    var settings = inputs.settings
    settings.includeRead = !unreadOnly
    let layout = TodayComposer.compose(inputs.library, settings: settings, now: now, calendar: calendar)
    if session == nil || restartSession {
      restartSession = false
      session = TodayScrollSession(initial: layout)
    } else {
      session?.receive(layout, isAtTop: isAtTop)
    }
  }

  /// Pull-to-refresh (and the Mac Refresh command): refresh every feed, then read Today again.
  /// Some or every feed failing shows the banner; success clears it; cancelling changes nothing.
  public func pullToRefresh() async {
    pullSequence += 1
    let pull = pullSequence
    let outcome = await refresh()
    // Overlapping pulls (if the refresh doesn't coalesce them): only the latest one started decides.
    if pull == pullSequence {
      apply(outcome)
    }
    await reload()
  }

  private func apply(_ outcome: TodayRefreshOutcome) {
    switch outcome {
    case .succeeded:
      refreshProblem = nil
    case .failed(let failed, let attempted):
      refreshProblem = TodayRefreshProblem(failed: failed, attempted: attempted)
    case .cancelled:
      break
    }
  }

  /// The banner's Try Again: the same pull again.
  public func retryRefresh() async {
    await pullToRefresh()
  }

  /// The unread-only setting changed: compose again with it, at once.
  public func setUnreadOnly(_ value: Bool) async {
    guard value != unreadOnly else { return }
    unreadOnly = value
    restartSession = true
    await reload()
  }

  /// The user tapped the pill; the view scrolls to the top.
  public func showNewStories() {
    session?.acceptNewStories()
  }

  #if canImport(os)
    nonisolated private static let log = Logger(subsystem: "studios.aureum.pulse", category: "Today")
  #endif

  /// Read failures are logged (the screen keeps what it shows, or offers Try Again).
  nonisolated private static func logReadFailure(_ error: any Error, generation: Int, newest: Int) {
    #if canImport(os)
      log.error(
        "Today read \(generation, privacy: .public) of \(newest, privacy: .public) failed: \(String(describing: error), privacy: .private)"
      )
    #endif
  }
}
