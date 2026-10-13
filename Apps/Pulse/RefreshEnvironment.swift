import FeedRefreshPipeline
import Foundation
import os
import RefreshCoordinator
import SwiftData
import SyncStore

/// App-wide refresh wiring (AUR-37): one coordinator for every trigger.
/// - iOS/iPadOS: BGAppRefreshTask registered in `init` (before launch finishes), next request
///   submitted at launch and when the app goes to the background.
/// - macOS: system background activity, plus the in-window timer (`PeriodicRefreshLoop`).
/// - Launch and pull-to-refresh are driven from `ContentView`.
@MainActor
final class RefreshEnvironment {
  nonisolated static let intervalKey = "refreshInterval"
  nonisolated private static let log = Logger(subsystem: "studios.aureum.pulse", category: "refresh")

  let container: ModelContainer
  let coordinator: RefreshCoordinator
  private var launchRefresh: Task<Void, Never>?
  #if os(iOS)
  let backgroundRunner: BackgroundRefreshRunner
  #elseif os(macOS)
  private let backgroundActivity: MacBackgroundActivityRefresh
  #endif

  init() {
    let container: ModelContainer
    do {
      container = try SyncStoreSchema.makeModelContainer()
    } catch {
      Self.log.fault("Persistent store unavailable, running in memory: \(String(describing: error), privacy: .public)")
      // swiftlint:disable:next force_try
      container = try! SyncStoreSchema.makeModelContainer(inMemory: true)
    }
    self.container = container
    let coordinator = FeedRefreshPipeline.makeCoordinator(container: container)
    self.coordinator = coordinator

    startLaunchRefresh()

    #if os(iOS)
    let runner = BackgroundRefreshRunner(
      coordinator: coordinator,
      scheduler: BGTaskRefreshScheduler(),
      interval: { RefreshEnvironment.interval },
      onScheduleError: { error in
        RefreshEnvironment.log.error("BGAppRefreshTask submit failed: \(String(describing: error), privacy: .public)")
      })
    backgroundRunner = runner
    BGTaskRefreshScheduler.register(runner: runner)
    scheduleNextBackgroundRefresh()
    #elseif os(macOS)
    backgroundActivity = MacBackgroundActivityRefresh(coordinator: coordinator)
    backgroundActivity.start(interval: Self.interval)
    #endif
  }

  /// The user's choice; a request to the OS, not a guarantee.
  nonisolated static var interval: RefreshInterval {
    UserDefaults.standard.string(forKey: intervalKey).flatMap(RefreshInterval.init(rawValue:)) ?? .hourly
  }

  /// `.launch` once per process. Owned here, not by a window's `.task`, so closing the first
  /// window doesn't cancel it (and a pull or Retry Now that joined it isn't affected anyway).
  private func startLaunchRefresh() {
    launchRefresh = Task { [coordinator] in
      await coordinator.refresh(.launch)
    }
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
