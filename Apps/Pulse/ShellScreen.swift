import AppShell
import FeedManagement
import SwiftUI

/// One screen per `ShellDestination` (AUR-47). Placeholders until their issues land: AUR-48 Today,
/// AUR-49 Following + folders, AUR-50 Saved + reader, AUR-52 Settings. Swap a case's body; the
/// shell (tabs / sidebar) doesn't change.
struct ShellScreen: View {
  let destination: ShellDestination
  let folders: [ShellFolder]
  let refresh: RefreshEnvironment
  let feedManagement: FeedManagementComposition
  /// The window's Feed management (its sheets are presented by `ContentView`).
  let feedManagementModel: FeedManagementModel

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
      // `pulse.home`: the first screen after onboarding (OnboardingJourneyTests).
      feedList(id: "pulse.home")
    case .following, .folder:
      feedList(id: destination.accessibilityID)
        // AUR-51: Add Feed / New Folder / OPML wherever feeds are listed.
        .toolbar {
          ToolbarItem(placement: .primaryAction) { FeedManagementMenu(model: feedManagementModel) }
        }
    case .saved:
      // Normally the Saved tab root (AppShellView lists it); here only if something pushes it.
      // Same row source as every tab root list (PQ2).
      ShellRootList(tab: .saved, rows: ShellSidebar.rootRows(for: .saved, folders: folders) ?? [], folders: folders)
    case .starred, .readLater:
      List {}
        .accessibilityIdentifier(destination.accessibilityID)
    case .settings:
      SettingsView(refresh: refresh, feedManagement: feedManagement)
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

/// Reader column on iPad/Mac until AUR-50 opens articles there.
struct ReaderPlaceholder: View {
  var body: some View {
    ContentUnavailableView(ShellCopy.noArticleSelected, systemImage: "doc.richtext")
      .accessibilityIdentifier("shell.reader.placeholder")
  }
}
