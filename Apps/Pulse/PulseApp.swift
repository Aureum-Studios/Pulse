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
  /// Read / hide / mark-all-read (AUR-55): saves, then tells the Today widget. The reader's
  /// read / unread goes through it (AUR-50).
  let libraryMutations: LibraryMutations
  /// The Today screen (AUR-48): library reader, pull-to-refresh, first-run loading, Add Feeds.
  let today: TodayEnvironment
  /// Saved lists and the reader (AUR-50).
  let reader: ReaderComposition

  init(backgroundRefresh: BackgroundRefreshForwarder) throws {
    sync = try SyncComposition()
    let todayChanges = TodayLibraryChanges()
    refresh = RefreshEnvironment(
      container: sync.modelContainer, backgroundRefresh: backgroundRefresh, todayChanges: todayChanges)
    sync.libraryChanges.connect(refresh.libraryChanges)
    libraryMutations = LibraryMutations(context: sync.modelContainer.mainContext, libraryChanges: sync.libraryChanges)
    // Before first run: a debug fixture seed must not count as a subscription.
    reader = ReaderComposition(sync: sync, libraryMutations: libraryMutations)
    today = TodayEnvironment(sync: sync, coordinator: refresh.coordinator)
    firstRun = FirstRunComposition(sync: sync, refresh: refresh.coordinator, todayActivity: today.libraryAdditionsRefresh)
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
        RootView(firstRun: session.firstRun, refresh: session.refresh, library: session.libraryMutations, today: session.today, reader: session.reader)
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
        SettingsView(refresh: session.refresh)
      }
    }
    #endif
  }
}
