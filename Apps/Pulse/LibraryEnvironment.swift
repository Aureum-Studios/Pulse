import FeedRefreshPipeline
import ItemActions
import Foundation
import LibraryActions
import RefreshCoordinator
import SettingsPresentation
import SwiftData
import SyncAvailability
import SyncStore

/// Session-wide list and settings wiring (AUR-52). Every list edit goes through one
/// `ItemStateMutating` (`ItemStateEdits`: read and hide via the session's `LibraryMutations`,
/// which also tells the Today widget; star and save in place), then tells
/// sync (fire-and-forget, like every local write) and recounts the app badge. Settings changes
/// apply as they happen; nothing waits for a restart.
@MainActor
final class LibraryEnvironment {
  let controller: SyncAvailabilityController
  let badge: UnreadBadgeRefresher
  let storage: StorageSettingsModel
  let reading: ReadingSettingsEditor
  let refreshInterval: RefreshIntervalSetting
  private let refresh: RefreshEnvironment
  private let edits: ItemStateEdits

  init(sync: SyncComposition, refresh: RefreshEnvironment, mutations: LibraryMutations) {
    let context = sync.modelContainer.mainContext
    controller = sync.controller
    badge = UnreadBadgeRefresher(context: context, badge: refresh.badge)
    storage = StorageSettingsModel(cache: SwiftDataCachedContent(context: context))
    reading = ReadingSettingsEditor(context: context)
    refreshInterval = RefreshIntervalSetting(
      context: context, defaults: .standard, key: RefreshEnvironment.intervalKey)
    self.refresh = refresh
    edits = ItemStateEdits(mutations: mutations, context: context)
  }

  /// A list's model; one per list screen.
  func makeListModel() -> ItemListModel {
    ItemListModel(mutations: edits, didChange: { [weak self] in self?.libraryDidChange() })
  }

  /// After a local item edit or a synced setting change.
  func libraryDidChange() {
    let controller = controller
    let badge = badge
    Task {
      await controller.localChangesDidOccur()
      await badge.libraryDidChange()
    }
  }

  func setShowUnreadBadge(_ show: Bool) {
    let controller = controller
    let badge = badge
    Task {
      try? await badge.setShowUnreadBadge(show)
      await controller.localChangesDidOccur()
    }
  }

  func setTextSize(_ value: Double) {
    do {
      try reading.setTextSize(value)
      Task { [controller] in await controller.localChangesDidOccur() }
    } catch {
      // Rolled back; the Stepper shows the stored value again.
    }
  }

  /// Settings → Refresh: saved for sync, mirrored for this device's schedulers, rescheduled now.
  func setRefreshInterval(_ interval: RefreshInterval) {
    do {
      try refreshInterval.choose(interval)
    } catch {
      return  // Rolled back; the picker shows the stored value again.
    }
    refresh.intervalDidChange(to: interval)
    Task { [controller] in await controller.localChangesDidOccur() }
  }

  /// The synced interval changed (e.g. on another device): reschedule here if it differs.
  func syncedRefreshIntervalDidChange() {
    if let interval = refreshInterval.mirrorSyncedInterval() {
      refresh.intervalDidChange(to: interval)
    }
  }
}
