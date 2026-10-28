import AppShell
import FollowingLibrary
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncStore

/// The app once first run is done (AUR-47): `AppShellView` (iPhone tabs, iPad/Mac sidebar) over
/// the shell's destinations. Also hosts the window-scoped refresh triggers: pull-to-refresh on the
/// feed screens and (macOS) the timer while this window is open.
struct ContentView: View {
  let refresh: RefreshEnvironment
  let following: FollowingActions
  /// Per window, so each Mac window / iPad scene keeps its own place.
  @State private var navigation = ShellNavigation(platform: .current)
  /// Unsorted: `ShellSidebar` owns the folder order.
  @Query private var folders: [Folder]
  /// Only for their ids: a feed screen closes when its feed goes (unsubscribed here or by sync).
  @Query private var feeds: [Feed]
  #if os(macOS)
  /// Read-only here; restarts the window timer when Settings changes the interval.
  @AppStorage(RefreshEnvironment.intervalKey) private var interval: RefreshInterval = .hourly
  #endif

  var body: some View {
    let shellFolders = folders.map(ShellFolder.init)
    AppShellView(navigation: navigation, folders: shellFolders) { destination in
      ShellScreen(destination: destination, folders: shellFolders, refresh: refresh, following: following)
    } detail: {
      ReaderPlaceholder()
    }
    .onChange(of: Set(shellFolders.map(\.id))) { _, ids in
      navigation.foldersDidChange(ids: ids)
    }
    .onChange(of: Set(feeds.map(\.normalizedURL))) { _, ids in
      navigation.feedsDidChange(ids: ids)
    }
    #if os(macOS)
    .task(id: interval) {
      // Cancelled when the window closes, and restarted when the interval changes.
      await refresh.windowTimerLoop().run()
    }
    #endif
  }
}

extension ShellFolder {
  /// The shell's copy of a library folder (AppShell stays free of SwiftData).
  init(_ folder: Folder) {
    self.init(id: folder.id, name: folder.name, sortOrder: folder.sortOrder)
  }
}
