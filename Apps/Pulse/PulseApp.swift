import LibraryLoading
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncAvailabilityUI
import SyncStore

/// Everything that needs the library store. Built only once the store opened (AUR-72): one store
/// for the whole app, sync (AUR-69) opens it and refresh (AUR-37) reuses it.
@MainActor
final class AppSession {
  let sync: SyncComposition
  let refresh: RefreshEnvironment
  /// First-run onboarding (AUR-70). Its decision starts here, once per loaded session.
  let firstRun: FirstRunComposition
  /// Read / hide / mark-all-read (AUR-55): saves, then tells the Today widget. The lists' read
  /// swipe and bulk hide use it (AUR-52, via `library`); the reader UI should too, rather than the
  /// model methods.
  let libraryMutations: LibraryMutations
  let library: LibraryEnvironment

  init(backgroundRefresh: BackgroundRefreshForwarder) throws {
    sync = try SyncComposition()
    #if DEBUG
    try UITestArticles.seedIfRequested(sync.modelContainer.mainContext)
    #endif
    refresh = RefreshEnvironment(container: sync.modelContainer, backgroundRefresh: backgroundRefresh)
    sync.libraryChanges.connect(refresh.libraryChanges)
    libraryMutations = LibraryMutations(context: sync.modelContainer.mainContext, libraryChanges: sync.libraryChanges)
    firstRun = FirstRunComposition(sync: sync, refresh: refresh.coordinator)
    library = LibraryEnvironment(sync: sync, refresh: refresh, mutations: libraryMutations)
  }
}

@main
struct PulseApp: App {
  // If the store can't be opened, every scene shows the data-load error screen (AUR-72).
  @State private var loader: LibraryLoader<AppSession>
  @Environment(\.scenePhase) private var scenePhase

  init() {
    // Launch-scoped, registered once before launch finishes even if the store fails to open
    // (iOS only accepts BGTask handlers then). A session attaches its runner when it loads,
    // at launch or after Try Again; until then background tasks complete with failure.
    let backgroundRefresh = BackgroundRefreshForwarder()
    #if os(iOS)
    BGTaskRefreshScheduler.register(forwarder: backgroundRefresh)
    #endif
    _loader = State(initialValue: LibraryLoader { try AppSession(backgroundRefresh: backgroundRefresh) })
  }

  var body: some Scene {
    WindowGroup {
      LibraryGate(loader) { session in
        RootView(firstRun: session.firstRun, refresh: session.refresh, library: session.library)
          .localOnlyNotice(session.sync.controller)
          // Every window (several on macOS) activates; SyncLifecycle runs the work once.
          .onAppear { session.sync.lifecycle.activate() }
          .modelContainer(session.sync.modelContainer)
      }
    }
    .onChange(of: scenePhase) { _, phase in
      // AUR-76: coming back to the foreground retries a sync-ID save that failed. No-op otherwise.
      if phase == .active, let sync = loader.session?.sync {
        Task { await sync.controller.retryDisabledSync() }
      }
      #if os(iOS)
        if phase == .background { loader.session?.refresh.scheduleNextBackgroundRefresh() }
      #endif
    }
    #if os(macOS)
    Settings {
      LibraryGate(loader) { session in
        SettingsView(refresh: session.refresh, library: session.library)
          .modelContainer(session.sync.modelContainer)
      }
    }
    #endif
  }
}
