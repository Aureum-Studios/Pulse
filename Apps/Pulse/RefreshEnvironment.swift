import FeedFetching
import FeedHealth
import FeedRefreshPipeline
import Following
import Foundation
import os
import RefreshCoordinator
import SwiftData
import SyncStore

/// App-wide refresh wiring (AUR-37): one coordinator for every trigger.
/// - iOS/iPadOS: BGAppRefreshTask. `PulseApp.init` registers a `BackgroundRefreshForwarder` once
///   (before launch finishes, whether or not the store opens); this environment attaches its
///   runner to it, and the next request is submitted at launch and when the app goes to the
///   background.
/// - macOS: system background activity, plus the in-window timer (`PeriodicRefreshLoop`).
/// - Launch refresh starts here in `init`, once per session (not per window); pull-to-refresh
///   comes from `ShellScreen`'s feed screens (`.refreshable`).
@MainActor
final class RefreshEnvironment {
  nonisolated static let intervalKey = "refreshInterval"
  nonisolated private static let log = Logger(subsystem: "studios.aureum.pulse", category: "refresh")

  let container: ModelContainer
  let coordinator: RefreshCoordinator
  /// Last successful feed refresh, shown in Settings (AUR-41). Persisted in UserDefaults.
  let lastRefreshStore: any LastRefreshStoring
  /// Health flags for Following (AUR-49), read from the coordinator's device-local health store.
  let health: FollowingHealthBoard
  private var healthChanges: Task<Void, Never>? = nil
  private var launchRefresh: Task<Void, Never>? = nil
  #if os(iOS)
  let backgroundRunner: BackgroundRefreshRunner
  #elseif os(macOS)
  private let backgroundActivity: MacBackgroundActivityRefresh
  #endif

  /// `container` is the app's single store, opened by `SyncComposition` (`StoreOpener`), so
  /// refresh writes land in the store that sync reads. `backgroundRefresh` is the launch-scoped
  /// BGTask target (iOS; macOS uses `NSBackgroundActivityScheduler` and ignores it).
  init(container: ModelContainer, backgroundRefresh: BackgroundRefreshForwarder) {
    self.container = container
    // Explicit app-level choice: last-refresh time lives in the standard defaults (AUR-41).
    let lastRefreshStore = UserDefaultsLastRefreshStore(defaults: .standard)
    self.lastRefreshStore = lastRefreshStore
    var postRefresh = PostRefreshDependencies.app()
    postRefresh.lastRefresh = lastRefreshStore
    var transport: any HTTPTransport = URLSessionHTTPTransport()
    #if DEBUG
      if UITestLibrary.isActive { transport = UITestLibrary.OfflineTransport() }
    #endif
    // One health store for the coordinator and the Following board; each write redraws the
    // flags. The board's default tracker is the coordinator's (same policy, same threshold).
    let (changes, changed) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
    let healthStore = InMemoryRefreshHealthStore { changed.yield($0) }
    #if DEBUG
      UITestLibrary.seedHealth(healthStore)
    #endif
    let health = FollowingHealthBoard { healthStore.health(for: $0) }
    self.health = health
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container, transport: transport, healthStore: healthStore, postRefresh: postRefresh)
    self.coordinator = coordinator

    #if os(iOS)
    let runner = BackgroundRefreshRunner(
      coordinator: coordinator,
      scheduler: BGTaskRefreshScheduler(),
      interval: { RefreshEnvironment.interval },
      onScheduleError: { error in
        RefreshEnvironment.log.error("BGAppRefreshTask submit failed: \(String(describing: error), privacy: .public)")
      })
    backgroundRunner = runner
    backgroundRefresh.attach(runner)
    scheduleNextBackgroundRefresh()
    #elseif os(macOS)
    backgroundActivity = MacBackgroundActivityRefresh(coordinator: coordinator)
    backgroundActivity.start(interval: Self.interval)
    #endif
    // `.launch` once per process. Owned here, not by a window's `.task`, so closing the first
    // window doesn't cancel it (and a pull or Retry Now that joined it isn't affected anyway).
    healthChanges = Task { [health] in
      for await _ in changes { health.healthDidChange() }
    }
    launchRefresh = Task { [coordinator] in
      await coordinator.refresh(.launch)
    }
  }

  /// The user's choice; a request to the OS, not a guarantee.
  nonisolated static var interval: RefreshInterval {
    UserDefaults.standard.string(forKey: intervalKey).flatMap(RefreshInterval.init(rawValue:)) ?? .hourly
  }

  /// Settings' interval picker (AUR-41) calls this after its `@AppStorage(intervalKey)` binding
  /// (the single writer of the key) stored the new value. Re-requests background refresh right
  /// away (iOS: replaces the pending BGAppRefreshTask request, or cancels it for manual-only;
  /// macOS: restarts the background activity). The macOS window timer restarts via
  /// `.task(id:)` in `ContentView`.
  func intervalDidChange(to interval: RefreshInterval) {
    #if os(iOS)
    scheduleNextBackgroundRefresh()
    #elseif os(macOS)
    backgroundActivity.start(interval: interval)
    #endif
  }

  #if os(iOS)
  func scheduleNextBackgroundRefresh() {
    do {
      try backgroundRunner.scheduleNext()
    } catch {
      Self.log.error("BGAppRefreshTask submit failed: \(String(describing: error), privacy: .public)")
    }
  }
  #endif

  #if os(macOS)
  func windowTimerLoop() -> PeriodicRefreshLoop {
    PeriodicRefreshLoop(coordinator: coordinator, interval: { RefreshEnvironment.interval })
  }
  #endif
}
