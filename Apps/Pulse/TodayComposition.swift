import Combine
import Foundation
import Onboarding
import OnboardingLibrary
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncStoreToday
import TodayComposer
import TodayPresentation
import os

/// Today screen wiring (AUR-48). Wiring only: the screen's rules live in `TodayScreenModel`
/// (TodayPresentation), the layout in `TodayComposer`, and the library read in
/// `SyncStoreTodayLibrary` (the same reader the widget bridge uses, AUR-55).
///
/// - Pull-to-refresh (and the Mac's Refresh / ⌘R) runs one `.pullToRefresh` pass on the app's
///   single `RefreshCoordinator`, then reads Today again.
/// - `libraryAdditionsRefresh` tracks the refresh of feeds just added: the first-run refresh (AUR-74,
///   started by `FirstRunComposition`) and the one after Add Feeds closes. While one runs and Today
///   has nothing yet, Today shows its loading state instead of an empty one.
/// - Add Feeds (empty states) hosts the onboarding ways in (starter picks, Paste URL, OPML) over a
///   fresh `FirstRunLibrary`, then refreshes what it added. Interim until the in-app Add Feed flow
///   (AUR-51) replaces it.
/// - Read-only: read / hide / mark-all-read go through `LibraryMutations` (AUR-55) once it's on
///   main; Today has no write path of its own.
@MainActor
final class TodayEnvironment {
  let libraryAdditionsRefresh = TodayRefreshActivity()
  private let library: any TodayLibraryProviding
  private let refresh: @MainActor () async -> Void
  private let addFeedsActions: @MainActor () -> (OnboardingActions, finish: @MainActor () async -> Void)

  init(sync: SyncComposition, coordinator: RefreshCoordinator) {
    library = SyncStoreTodayLibrary(modelContainer: sync.modelContainer)
    refresh = {
      let report = await coordinator.refresh(.pullToRefresh)
      Self.log(report)
    }
    addFeedsActions = {
      let library = FirstRunComposition.library(sync: sync, refresh: coordinator)
      #if DEBUG
        if let stub = FirstRunComposition.stubActions(arguments: ProcessInfo.processInfo.arguments) {
          return (stub, { await library.onboardingDidFinish() })
        }
      #endif
      return (FirstRunComposition.libraryActions(library), { await library.onboardingDidFinish() })
    }
    #if DEBUG
      applyFixture(ProcessInfo.processInfo.arguments)
    #endif
  }

  nonisolated private static let log = Logger(subsystem: "studios.aureum.pulse", category: "Today")

  /// What a pull did. Today has no failure note yet (FeedHealth's banner shows feed failures).
  nonisolated private static func log(_ report: RefreshReport) {
    let failed = report.failed.count
    if report.wasCancelled || failed > 0 {
      log.error(
        "Today pull-to-refresh: wasCancelled=\(report.wasCancelled, privacy: .public) failed=\(failed, privacy: .public) succeeded=\(report.succeeded.count, privacy: .public) skippedForBackoff=\(report.skippedForBackoff.count, privacy: .public)"
      )
    } else {
      log.info(
        "Today pull-to-refresh: wasCancelled=false failed=0 succeeded=\(report.succeeded.count, privacy: .public) skippedForBackoff=\(report.skippedForBackoff.count, privacy: .public)"
      )
    }
  }

  func makeModel() -> TodayScreenModel {
    TodayScreenModel(library: fixture ?? library, libraryAdditionsRefresh: libraryAdditionsRefresh, refresh: fixtureRefresh ?? refresh)
  }

  func makeAddFeeds() -> TodayAddFeeds {
    let (actions, finish) = addFeedsActions()
    return TodayAddFeeds(router: OnboardingRouter(model: OnboardingModel(), actions: actions), finish: finish)
  }

  /// Starts the refresh of the feeds Add Feeds added (once its sheet closes), shown as loading.
  func addFeedsDidClose(_ addFeeds: TodayAddFeeds) {
    libraryAdditionsRefresh.track { await addFeeds.finish() }
  }

  #if DEBUG
    private var fixture: (any TodayLibraryProviding)?
    private var fixtureRefresh: (@MainActor () async -> Void)?
  #else
    private var fixture: (any TodayLibraryProviding)? { nil }
    private var fixtureRefresh: (@MainActor () async -> Void)? { nil }
  #endif
}

/// One Add Feeds sheet: the onboarding ways in over a fresh library writer.
@MainActor
final class TodayAddFeeds: Identifiable {
  nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
  let router: OnboardingRouter
  let finish: @MainActor () async -> Void
  init(router: OnboardingRouter, finish: @escaping @MainActor () async -> Void) {
    self.router = router
    self.finish = finish
  }
}

/// `ShellScreen`'s Today destination: `TodayView` over one model per window.
struct TodayScreen: View {
  let environment: TodayEnvironment
  @State private var model: TodayScreenModel
  /// The Add Feeds sheet on screen.
  @State private var addFeeds: TodayAddFeeds?
  /// The last sheet opened, kept until its dismissal starts the refresh of what it added.
  @State private var openedAddFeeds: TodayAddFeeds?

  init(environment: TodayEnvironment) {
    self.environment = environment
    _model = State(initialValue: environment.makeModel())
  }

  var body: some View {
    TodayView(model: model, onAddFeeds: {
      let sheet = environment.makeAddFeeds()
      openedAddFeeds = sheet
      addFeeds = sheet
    })
      .task { await model.reload() }
      // The first-run (or Add Feeds) refresh ended: show what it stored, or the empty state.
      .onChange(of: environment.libraryAdditionsRefresh.isRunning) { _, running in
        if !running { Task { await model.reload() } }
      }
      // Any library write (refresh, sync, first run): read again. Coalesced; the model keeps the
      // reader's place and raises the new-stories pill while scrolled down.
      .onReceive(
        NotificationCenter.default.publisher(for: ModelContext.didSave)
          .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
      ) { _ in
        Task { await model.reload() }
      }
      .sheet(item: $addFeeds, onDismiss: addFeedsDidDismiss) { sheet in
        // Done after a load or Skip; swiping it away also keeps (and refreshes) what was added.
        OnboardingHost(router: sheet.router) { step in
          if step == .finished { addFeeds = nil }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
      }
  }

  private func addFeedsDidDismiss() {
    if let sheet = openedAddFeeds {
      openedAddFeeds = nil
      environment.addFeedsDidClose(sheet)
    }
    Task { await model.reload() }
  }
}

#if DEBUG
  // Debug-only launch argument (UI tests, QA). Release builds don't read it.
  extension TodayEnvironment {
    /// `noFeeds` / `stories` / `loading`: Today reads an in-memory library instead of the store
    /// (nothing is written). Pull-to-refresh "fetches" the fixture stories. `loading` also holds
    /// the first-run refresh running for a few seconds, over a library with nothing in it yet.
    static let fixtureArgument = "-PulseTodayFixture"

    fileprivate func applyFixture(_ arguments: [String]) {
      guard let index = arguments.firstIndex(of: Self.fixtureArgument), index + 1 < arguments.count else { return }
      let fixture: FixtureTodayLibrary
      switch arguments[index + 1] {
      case "noFeeds": fixture = FixtureTodayLibrary(.noFeeds)
      case "stories": fixture = FixtureTodayLibrary(.stories)
      case "loading":
        // Held until the first pull, like a first-run refresh still fetching.
        fixture = FixtureTodayLibrary(.noItems)
        let pulled = FixturePull()
        libraryAdditionsRefresh.track { await pulled.wait() }
        self.fixture = fixture
        fixtureRefresh = {
          fixture.content = .stories
          pulled.open()
        }
        return
      default: return
      }
      self.fixture = fixture
      fixtureRefresh = { fixture.content = .stories }
    }
  }

  /// Resumes the fixture's held "first-run refresh" on the first pull.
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

  /// In-memory Today library for the fixture launch argument.
  final class FixtureTodayLibrary: TodayLibraryProviding, @unchecked Sendable {
    enum Content { case noFeeds, noItems, stories }
    private let lock = NSLock()
    private var _content: Content
    init(_ content: Content) { _content = content }

    var content: Content {
      get { lock.withLock { _content } }
      set { lock.withLock { _content = newValue } }
    }

    func todayInputs(now: Date) async throws -> TodayInputs {
      let feed = TodayFeed(id: "https://fixture.example/feed", title: "Pulse Fixture")
      switch content {
      case .noFeeds: return TodayInputs()
      case .noItems: return TodayInputs(library: TodayLibrarySnapshot(feeds: [feed]))
      case .stories:
        let items = (0..<6).map { index in
          let date = now.addingTimeInterval(Double(-index) * 25 * 60 - 60)
          return TodayItem(
            id: "fixture-\(index)", feedID: feed.id, title: "Fixture story \(index)",
            summary: "A story from the Today fixture.", published: date, firstSeenAt: date,
            imageURL: nil, isUnread: true)
        }
        return TodayInputs(library: TodayLibrarySnapshot(feeds: [feed], items: items))
      }
    }
  }
#endif
