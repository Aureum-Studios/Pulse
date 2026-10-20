import Foundation
import SwiftData
import SyncStoreToday
import TodayComposer
import WidgetBridge
#if canImport(os)
import os
#endif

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
  /// What the app passes as `PostRefreshDependencies.widgets`: the bridge over the app-group file
  /// store (``PulseAppGroup/identifier``) and `WidgetCenter`. When this process can't reach the
  /// app group (no entitlement), it logs and returns `NoWidgetBridge`; refresh is unaffected.
  public static func appWidgetBridge(
    container: ModelContainer, appGroup: String = PulseAppGroup.identifier
  ) -> any WidgetBridging {
    guard let store = FileWidgetSnapshotStore.appGroup(appGroup) else {
      #if canImport(os)
      Logger(subsystem: "studios.aureum.pulse", category: "widgets").error(
        "App group \(appGroup, privacy: .public) unavailable; the Today widget snapshot is not written")
      #endif
      return NoWidgetBridge()
    }
    return todayWidgetBridge(container: container, store: store, reloader: WidgetCenterTimelineReloader())
  }
  #endif
}
