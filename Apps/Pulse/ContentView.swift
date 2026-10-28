import AppShell
import FeedManagement
import FeedManagementLibrary
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncStore

/// The app once first run is done (AUR-47): `AppShellView` (iPhone tabs, iPad/Mac sidebar) over
/// the shell's destinations. Also hosts the window-scoped refresh triggers: pull-to-refresh on the
/// feed screens and (macOS) the timer while this window is open.
struct ContentView: View {
  let refresh: RefreshEnvironment
  let feedManagement: FeedManagementComposition
  /// Per window: this window's Add Feed / folder / OPML sheets (AUR-51).
  @State private var feedManagementModel: FeedManagementModel
  /// Per window, so each Mac window / iPad scene keeps its own place.
  @State private var navigation = ShellNavigation(platform: .current)
  /// Unsorted: `ShellSidebar` owns the folder order.
  @Query private var folders: [Folder]
  @Query private var feeds: [Feed]
  #if os(macOS)
  /// Read-only here; restarts the window timer when Settings changes the interval.
  @AppStorage(RefreshEnvironment.intervalKey) private var interval: RefreshInterval = .hourly
  #endif

  init(refresh: RefreshEnvironment, feedManagement: FeedManagementComposition) {
    self.refresh = refresh
    self.feedManagement = feedManagement
    _feedManagementModel = State(initialValue: feedManagement.makeModel())
  }

  var body: some View {
    let shellFolders = folders.map(ShellFolder.init)
    let model = feedManagementModel
    let library = ManagedLibrary(feeds: feeds, folders: folders)
    AppShellView(navigation: navigation, folders: shellFolders) { destination in
      ShellScreen(
        destination: destination, folders: shellFolders, refresh: refresh, feedManagement: feedManagement,
        feedManagementModel: model)
    } detail: {
      ReaderPlaceholder()
    }
    .feedManagementPresentations(model, library: library)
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

extension ShellFolder {
  /// The shell's copy of a library folder (AppShell stays free of SwiftData).
  init(_ folder: Folder) {
    self.init(id: folder.id, name: folder.name, sortOrder: folder.sortOrder)
  }
}
