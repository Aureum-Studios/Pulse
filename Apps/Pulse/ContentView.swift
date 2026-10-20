import AppShell
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncStore

/// The app once first run is done (AUR-47): `AppShellView` (iPhone tabs, iPad/Mac sidebar) over
/// the shell's destinations. Also hosts the window-scoped refresh triggers: pull-to-refresh on the
/// feed screens and (macOS) the timer while this window is open.
struct ContentView: View {
  let refresh: RefreshEnvironment
  /// Per window, so each Mac window / iPad scene keeps its own place.
  @State private var navigation = ShellNavigation()
  @Query(sort: [SortDescriptor(\Folder.sortOrder), SortDescriptor(\Folder.name)]) private var folders: [Folder]
  #if os(macOS)
  /// Read-only here; restarts the window timer when Settings changes the interval.
  @AppStorage(RefreshEnvironment.intervalKey) private var interval: RefreshInterval = .hourly
  #endif

  var body: some View {
    let shellFolders = folders.map { ShellFolder(id: $0.id, name: $0.name, sortOrder: $0.sortOrder) }
    AppShellView(navigation: navigation, folders: shellFolders) { destination in
      ShellScreen(destination: destination, folders: shellFolders, refresh: refresh)
    } detail: {
      ReaderPlaceholder()
    }
    .onChange(of: Set(shellFolders.map(\.id))) { _, ids in
      navigation.foldersDidChange(ids: ids)
    }
    #if os(macOS)
    .task(id: interval) {
      // Cancelled when the window closes, and restarted when the interval changes.
      await refresh.windowTimerLoop().run()
    }
    #endif
  }
}
