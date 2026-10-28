import FeedRefreshPipeline
import ItemActions
import LibraryActions
import SettingsPresentation
import SwiftData
import SyncAvailability

/// Session-wide list and settings wiring (AUR-52). Every list edit goes through one
/// `ItemStateMutating` (interim `ItemStateEdits` until AUR-55's `LibraryMutations`), then tells
/// sync (fire-and-forget, like every local write) and recounts the app badge. Settings changes
/// apply as they happen; nothing waits for a restart.
@MainActor
final class LibraryEnvironment {
  let controller: SyncAvailabilityController
  let badge: UnreadBadgeRefresher
  let storage: StorageSettingsModel
  let reading: ReadingSettingsEditor
  private let edits: ItemStateEdits

  init(sync: SyncComposition, refresh: RefreshEnvironment) {
    let context = sync.modelContainer.mainContext
    controller = sync.controller
    badge = UnreadBadgeRefresher(context: context, badge: refresh.badge)
    storage = StorageSettingsModel(cache: SwiftDataCachedContent(context: context))
    reading = ReadingSettingsEditor(context: context)
    edits = ItemStateEdits(context: context)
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
}
