import Foundation
import SwiftData
import SyncStoreToday
import TodayComposer
import WidgetBridge

// AUR-55: the post-refresh widget hand-off (`PostRefreshStep`'s third step) is the WidgetBridge:
// compose Today from the store the refresh just wrote, write the snapshot to the app group, reload.

extension TodayWidgetBridge: WidgetBridging {}

extension FeedRefreshPipeline {
  /// A ``TodayWidgetBridge`` reading Today's inputs from `container` (the store refresh writes to).
  public static func todayWidgetBridge(
    container: ModelContainer,
    store: any WidgetSnapshotStoring,
    reloader: any WidgetTimelineReloading,
    clock: any TodayClock = SystemTodayClock(),
    calendar: Calendar = .current,
    cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit
  ) -> TodayWidgetBridge {
    TodayWidgetBridge(
      library: SyncStoreTodayLibrary(modelContainer: container), store: store, reloader: reloader,
      clock: clock, calendar: calendar, cardLimit: cardLimit)
  }

  #if canImport(WidgetKit)
  /// The bridge over the app-group file store (``PulseAppGroup/identifier``) and `WidgetCenter`, or
  /// nil when this process can't reach the app group. That nil is only a backstop: on macOS
  /// `containerURL` returns a URL even without the entitlement, so whether to build this at all is
  /// the app's decision (the `PULSE_APP_GROUP` compilation condition, `RefreshEnvironment`).
  public static func appWidgetBridge(
    container: ModelContainer, appGroup: String = PulseAppGroup.identifier
  ) -> (any WidgetBridging)? {
    FileWidgetSnapshotStore.appGroup(appGroup).map {
      todayWidgetBridge(container: container, store: $0, reloader: WidgetCenterTimelineReloader())
    }
  }
  #endif
}
