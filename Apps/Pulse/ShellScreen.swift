import AppShell
import SwiftUI

/// One screen per `ShellDestination` (AUR-47). Today is `TodayScreen` (AUR-48); placeholders until
/// their issues land: AUR-49 Following + folders, AUR-52 Settings. Swap a case's body; the
/// shell (tabs / sidebar) doesn't change. Saved and the reader: AUR-50.
struct ShellScreen: View {
  let destination: ShellDestination
  let folders: [ShellFolder]
  let refresh: RefreshEnvironment
  let today: TodayEnvironment
  let reader: ReaderComposition
  let navigation: ShellNavigation

  var body: some View {
    if destination == .settings {
      // SettingsView sets its own title (it's also the macOS Settings window).
      screen
    } else {
      screen
        .navigationTitle(destination.title(folders: folders))
    }
  }

  @ViewBuilder private var screen: some View {
    switch destination {
    case .today:
      // `pulse.home` (TodayAccessibilityID.screen): the first screen after onboarding
      // (OnboardingJourneyTests, AppShellSmokeTests, TodayJourneyTests).
      TodayScreen(environment: today)
    case .following, .folder:
      feedList(id: destination.accessibilityID)
    case .saved:
      // Normally the Saved tab root (AppShellView lists it); here only if something pushes it.
      // Same row source as every tab root list (PQ2).
      ShellRootList(tab: .saved, rows: ShellSidebar.rootRows(for: .saved, folders: folders) ?? [], folders: folders)
    case .starred:
      SavedListScreen(list: .starred, navigation: navigation)
    case .readLater:
      SavedListScreen(list: .readLater, navigation: navigation)
    case .reader(let context):
      // iPhone: pushed on its list's stack. iPad / Mac show it in the detail column instead.
      ReaderScreen(context: context, reader: reader, navigation: navigation)
    case .settings:
      SettingsView(refresh: refresh)
        .accessibilityIdentifier(destination.accessibilityID)
    }
  }

  private func feedList(id: String) -> some View {
    List {}
      .accessibilityIdentifier(id)
      .refreshable {
        await refresh.coordinator.refresh(.pullToRefresh)
      }
  }
}

/// Reader column on iPad/Mac while no article is open.
struct ReaderPlaceholder: View {
  var body: some View {
    ContentUnavailableView(ShellCopy.noArticleSelected, systemImage: "doc.richtext")
      .accessibilityIdentifier("shell.reader.placeholder")
  }
}
