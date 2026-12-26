import RefreshCoordinator
import RefreshPresentation
import SettingsPresentation
import SwiftUI
import TodayPresentation

/// Settings → Refresh (AUR-41): interval picker (a request to the OS, applied via
/// `RefreshEnvironment.intervalDidChange`), best-effort explanation, and last successful refresh.
struct RefreshSettingsSection: View {
  let refresh: RefreshEnvironment
  @Environment(\.locale) private var locale
  @AppStorage(RefreshEnvironment.intervalKey) private var interval: RefreshInterval = .hourly

  var body: some View {
    Section {
      Picker(RefreshSettingsCopy.intervalLabel, selection: $interval) {
        ForEach(RefreshInterval.allCases, id: \.self) { option in
          Text(RefreshSettingsCopy.title(for: option)).tag(option)
        }
      }
      .onChange(of: interval) { _, newValue in refresh.intervalDidChange(to: newValue) }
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

/// Settings root. Only the Refresh section exists so far.
struct SettingsView: View {
  let refresh: RefreshEnvironment

  var body: some View {
    Form {
      RefreshSettingsSection(refresh: refresh)
      TodaySettingsSection(unreadOnly: Bindable(TodayUnreadOnlySetting.shared).unreadOnly)
    }
    .formStyle(.grouped)
    .navigationTitle("Settings")
  }
}
