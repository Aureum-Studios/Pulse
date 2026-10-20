import LibraryLoading
import SwiftData
import SwiftUI
import SyncAvailabilityUI

/// Everything that needs the library store. Built only once the store opened (AUR-72): one store
/// for the whole app, sync (AUR-69) opens it and refresh (AUR-37) reuses it.
@MainActor
final class AppSession {
  let sync: SyncComposition
  let refresh: RefreshEnvironment

  /// `isRetry`: opened from the error screen's Retry, after launch finished.
  init(isRetry: Bool) throws {
    sync = try SyncComposition()
    refresh = RefreshEnvironment(container: sync.modelContainer, registersBackgroundTask: !isRetry)
  }
}

@main
struct PulseApp: App {
  // If the store can't be opened, every window shows the data-load error screen (AUR-72).
  @State private var library: LibraryLoader<AppSession>
  @Environment(\.scenePhase) private var scenePhase

  init() {
    _library = State(initialValue: LibraryLoader(load: AppSession.init(isRetry:)))
  }

  var body: some Scene {
    WindowGroup {
      RootView(library: library)
    }
    #if os(iOS)
      .onChange(of: scenePhase) { _, phase in
        if phase == .background { library.library?.refresh.scheduleNextBackgroundRefresh() }
      }
    #endif
    #if os(macOS)
    Settings {
      if let session = library.library {
        SettingsView(refresh: session.refresh)
      } else {
        LibraryLoadErrorView(retry: library.retry)
      }
    }
    #endif
  }
}

/// The app, or the data-load error screen (with Retry) when the library couldn't be opened.
private struct RootView: View {
  let library: LibraryLoader<AppSession>

  var body: some View {
    switch library.state {
    case .loaded(let session):
      ContentView(refresh: session.refresh)
        .localOnlyNotice(session.sync.controller)
        // Every window (several on macOS) activates; SyncLifecycle runs the work once.
        .onAppear { session.sync.lifecycle.activate() }
        .modelContainer(session.sync.modelContainer)
    case .failed:
      LibraryLoadErrorView(retry: library.retry)
    }
  }
}
