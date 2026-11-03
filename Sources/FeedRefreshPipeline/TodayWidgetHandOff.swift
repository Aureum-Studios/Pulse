import Foundation
import SwiftData
import SyncStore
import SyncStoreToday
import TodayComposer
import WidgetBridge
#if canImport(os)
import os
#endif

// AUR-55: the post-refresh widget hand-off (`PostRefreshStep`'s third step) is the WidgetBridge:
// compose Today from the store the refresh just wrote, write the snapshot to the app group, reload.

extension TodayWidgetBridge: WidgetBridging {}

// r2 B4: the same bridge follows library changes (read, hide, mark-all-read, remote changes
// applied by sync) through the `LibraryMutations` / `SyncEngine` port.
extension TodayWidgetBridge: LibraryChangeObserving {}

/// What the app should use as its widget hand-off, decided by ``WidgetBridgeGate`` (r2 B2). The app
/// only maps it: `.misconfigured` is a Debug assertion plus `NoWidgetBridge`.
public enum AppWidgetHandOff {
  /// Not built with the app-group entitlement: no snapshot is written.
  case off
  /// The bridge over the app group, used after refresh and for library changes.
  case bridge(TodayWidgetBridge)
  /// Built as entitled but the app-group container is unreachable.
  case misconfigured
  /// A UI-test / sample-data run (``WidgetSnapshotIsolation``, AUR-56): no snapshot is written and
  /// the real widget is never reloaded.
  case isolated
}

extension FeedRefreshPipeline {
  /// A ``TodayWidgetBridge`` reading Today's inputs from `container` (the store refresh writes to).
  public static func todayWidgetBridge(
    container: ModelContainer,
    store: any WidgetSnapshotStoring,
    reloader: any WidgetTimelineReloading,
    thumbnails: ThumbnailPrefetcher = .none(),
    clock: any TodayClock = SystemTodayClock(),
    calendar: Calendar = .current,
    cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit
  ) -> TodayWidgetBridge {
    TodayWidgetBridge(
      library: SyncStoreTodayLibrary(modelContainer: container), store: store, reloader: reloader,
      clock: clock, calendar: calendar, cardLimit: cardLimit, thumbnails: thumbnails)
  }

  #if canImport(WidgetKit)
  /// The app's widget hand-off. `appGroupEntitled` is the app's build-time answer (the
  /// `PULSE_APP_GROUP` compilation condition): on macOS `containerURL` returns a URL even without
  /// the entitlement, so reachability alone can't decide. `appGroupStore` is only called when
  /// entitled and not `isolated` (``WidgetSnapshotIsolation``). The bridge writes to the app group (``PulseAppGroup/identifier``, the same ID on iOS
  /// and macOS), downloads thumbnails into its `Thumbnails/` folder, and reloads via `WidgetCenter`.
  public static func appWidgetHandOff(
    container: ModelContainer,
    appGroupEntitled: Bool,
    isolated: Bool = false,
    appGroupStore: () -> (any WidgetSnapshotStoring)? = { FileWidgetSnapshotStore.appGroup() }
  ) -> AppWidgetHandOff {
    var store: (any WidgetSnapshotStoring)?
    let gate = WidgetBridgeGate.resolve(appGroupEntitled: appGroupEntitled, isolated: isolated) {
      store = appGroupStore()
      return store != nil
    }
    switch gate {
    case .off: return .off
    case .misconfigured: return .misconfigured
    case .isolated: return .isolated
    case .bridge:
      guard let store else { return .misconfigured }
      return .bridge(
        todayWidgetBridge(
          container: container, store: store, reloader: WidgetCenterTimelineReloader(),
          thumbnails: appGroupThumbnails()))
    }
  }

  /// Thumbnails in the app group, or none (text-only cards, logged, r3 O5) when this process can't
  /// reach the group's container.
  static func appGroupThumbnails(
    _ store: () -> FileThumbnailStore? = { FileThumbnailStore.appGroup() }
  ) -> ThumbnailPrefetcher {
    guard let store = store() else {
      #if canImport(os)
      Logger(subsystem: "studios.aureum.pulse", category: "widgets")
        .error("App group container unreachable: widget thumbnails are off, cards are text-only")
      #endif
      return .none()
    }
    return ThumbnailPrefetcher(store: store)
  }
  #endif
}
