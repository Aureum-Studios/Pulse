import RefreshCoordinator
import RefreshPresentation
import SettingsPresentation
import SwiftData
import SwiftUI
import SyncStore

/// Settings → Refresh (AUR-41): interval picker (a request to the OS), best-effort explanation,
/// and last successful refresh. The interval is the synced setting (AUR-52); setting it goes
/// through `LibraryEnvironment.setRefreshInterval`, which reschedules at once.
struct RefreshSettingsSection: View {
  let refresh: RefreshEnvironment
  @Binding var interval: RefreshInterval
  @Environment(\.locale) private var locale

  var body: some View {
    Section {
      Picker(RefreshSettingsCopy.intervalLabel, selection: $interval) {
        ForEach(RefreshInterval.allCases, id: \.self) { option in
          Text(RefreshSettingsCopy.title(for: option)).tag(option)
        }
      }
      // Re-evaluated every minute so "5 minutes ago" stays current while Settings is open.
      TimelineView(.periodic(from: .now, by: 60)) { context in
        LabeledContent(
          RefreshSettingsCopy.lastRefreshedLabel,
          value: RefreshSettingsCopy.lastRefreshed(
            refresh.lastRefreshStore.lastSuccessfulRefresh, now: context.date, locale: locale))
      }
    } header: {
      Text(RefreshSettingsCopy.sectionTitle)
    } footer: {
      Text(RefreshSettingsCopy.backgroundExplanation)
    }
  }
}

/// Settings root (iPhone tab, iPad/Mac sidebar destination, and the macOS Settings window):
/// Refresh (AUR-41), then Reading, Storage and iCloud (AUR-52). Every change applies at once.
struct SettingsView: View {
  let refresh: RefreshEnvironment
  let library: LibraryEnvironment
  @Query private var settings: [SyncStore.Settings]

  var body: some View {
    let current = settings.first
    Form {
      RefreshSettingsSection(
        refresh: refresh,
        interval: Binding(
          get: { current.map { RefreshInterval(storedSeconds: $0.refreshIntervalSeconds) } ?? library.refreshInterval.interval },
          set: { library.setRefreshInterval($0) }))
      ReadingSettingsSection(
        textSize: current?.textSize ?? SyncStore.Settings.defaultTextSize,
        setTextSize: { library.setTextSize($0) },
        showUnreadBadge: Binding(
          get: { current?.showUnreadBadge ?? SyncStore.Settings.defaultShowUnreadBadge },
          set: { library.setShowUnreadBadge($0) }))
      StorageSettingsSection(model: library.storage)
      ICloudStatusSection(row: ICloudStatusRow(library.controller.status))
    }
    .formStyle(.grouped)
    .navigationTitle("Settings")
  }
}
