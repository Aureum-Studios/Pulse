import AppShell
import Following
import FollowingLibrary
import SwiftUI

/// One screen per `ShellDestination` (AUR-47); Following, folders and a feed are AUR-49's.
/// Placeholders until their issues land: AUR-48 Today, AUR-50 Saved + reader, AUR-52 Settings.
/// Swap a case's body; the shell (tabs / sidebar) doesn't change.
struct ShellScreen: View {
  let destination: ShellDestination
  let folders: [ShellFolder]
  let refresh: RefreshEnvironment
  let following: FollowingActions

  var body: some View {
    if destination == .settings {
      // SettingsView sets its own title (it's also the macOS Settings window).
      screen
    } else if case .feed = destination {
      // FeedScreen titles itself with the feed's name.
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
      if let scope = FollowingScope(destination) {
        FollowingScreen(scope: scope, folders: folders, refresh: refresh, following: following)
      }
    case .feed(let id):
      FeedScreen(feedID: id, refresh: refresh, following: following)
        .accessibilityIdentifier(destination.accessibilityID)
    case .saved:
      // Normally the Saved tab root (AppShellView lists it); here only if something pushes it.
      // Same row source as every tab root list (PQ2).
      ShellRootList(tab: .saved, rows: ShellSidebar.rootRows(for: .saved, folders: folders) ?? [], folders: folders)
    case .starred, .readLater:
      List {}
        .accessibilityIdentifier(destination.accessibilityID)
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

/// Reader column on iPad/Mac until AUR-50 opens articles there.
struct ReaderPlaceholder: View {
  var body: some View {
    ContentUnavailableView(ShellCopy.noArticleSelected, systemImage: "doc.richtext")
      .accessibilityIdentifier("shell.reader.placeholder")
  }
}
