import AppShell
import LibraryActions
import SwiftUI

/// One screen per `ShellDestination` (AUR-47). Placeholders until their issues land: AUR-48 Today,
/// AUR-49 Following + folders, AUR-50 reader. Starred and Read Later are AUR-52's article lists
/// (swipes, multi-select bulk actions, unread filter). Swap a case's body; the shell (tabs /
/// sidebar) doesn't change.
struct ShellScreen: View {
  let destination: ShellDestination
  let folders: [ShellFolder]
  let refresh: RefreshEnvironment
  let library: LibraryEnvironment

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
    case .saved:
      // Normally the Saved tab root (AppShellView lists it); here only if something pushes it.
      // Same row source as every tab root list (PQ2).
      ShellRootList(tab: .saved, rows: ShellSidebar.rootRows(for: .saved, folders: folders) ?? [], folders: folders)
    case .starred:
      LibraryItemListScreen(scope: .starred, makeModel: library.makeListModel)
        .accessibilityIdentifier(destination.accessibilityID)
    case .readLater:
      LibraryItemListScreen(scope: .savedForLater, makeModel: library.makeListModel)
        .accessibilityIdentifier(destination.accessibilityID)
    case .settings:
      SettingsView(refresh: refresh, library: library)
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
