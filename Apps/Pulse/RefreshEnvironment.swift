import FeedRefreshPipeline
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
  /// Told after read / hide / mark-all-read saves and applied sync rounds (AUR-55): the Today
  /// widget bridge, or nobody when the bridge is off. `AppSession` connects it to the store's
  /// `LibraryChangeRelay`.
  let libraryChanges: any LibraryChangeObserving
  /// The app badge, one per session: the post-refresh step and Settings / list edits
  /// (`UnreadBadgeRefresher`, AUR-52) share its once-per-process permission gate.
  let badge: any UnreadBadgeSetting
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
    // AUR-55: after each refresh, write the Today widget snapshot to the app group and reload the
    // widget's timelines; the same bridge follows library changes (`libraryChanges`). Only when
    // built with `PULSE_APP_GROUP` (set together with the app-group entitlement); otherwise
    // `NoWidgetBridge` on every platform.
    let widgets = Self.widgetHandOff(container: container)
    postRefresh.widgets = widgets.refresh
    libraryChanges = widgets.libraryChanges
    self.badge = postRefresh.badge
    let coordinator = FeedRefreshPipeline.makeCoordinator(
      container: container, postRefresh: postRefresh)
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
    launchRefresh = Task { [coordinator] in
      await coordinator.refresh(.launch)
    }
  }

  /// Set `PULSE_APP_GROUP` in `SWIFT_ACTIVE_COMPILATION_CONDITIONS` only together with the
  /// app-group entitlement (`group.studios.aureum.pulse`, `PulseAppGroup.identifier`; the same ID on
  /// iOS and macOS, where the provisioning profile must carry it too). Without it no widget
  /// snapshot is written on any platform: on macOS `containerURL` hands out a group container even
  /// to an app without the entitlement, so reachability can't be the test.
  nonisolated static var appGroupEntitled: Bool {
    #if PULSE_APP_GROUP
      true
    #else
      false
    #endif
  }

  /// The widget hand-off for this build (AUR-55). The decision is `WidgetBridgeGate`'s (tested in
  /// the package); this only maps it.
  private static func widgetHandOff(
    container: ModelContainer
  ) -> (refresh: any WidgetBridging, libraryChanges: any LibraryChangeObserving) {
    switch FeedRefreshPipeline.appWidgetHandOff(container: container, appGroupEntitled: appGroupEntitled) {
    case .bridge(let bridge):
      return (bridge, bridge)
    case .off:
      log.info("PULSE_APP_GROUP not set; the Today widget snapshot is not written")
    case .misconfigured:
      // Entitled build, unreachable container: the entitlement is missing or doesn't match
      // `PulseAppGroup.identifier`. Loud in Debug; Release logs and carries on.
      log.error("App group unavailable despite PULSE_APP_GROUP; the Today widget snapshot is not written")
      assertionFailure("PULSE_APP_GROUP is set but the app group container is unreachable; check the entitlement")
    }
    return (NoWidgetBridge(), NoLibraryChangeObserver())
  }

  /// The user's choice (device mirror of the synced setting); a request to the OS, not a guarantee.
  nonisolated static var interval: RefreshInterval {
    UserDefaults.standard.string(forKey: intervalKey).flatMap(RefreshInterval.init(rawValue:)) ?? .hourly
  }

  /// Called after `intervalKey` (this device's mirror of the synced interval, kept by
  /// `LibraryEnvironment` / `RefreshIntervalSetting`, AUR-52) changed: from Settings' picker, or
  /// from a value synced from another device. Re-requests background refresh right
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
