import SwiftData
import SwiftUI
import SyncAvailabilityUI

@main
struct PulseApp: App {
  // One store for the whole app: sync (AUR-69) opens it, refresh (AUR-37) reuses it.
  @State private var sync: SyncComposition
  @State private var refresh: RefreshEnvironment
  @State private var firstRun: FirstRunComposition
  @Environment(\.scenePhase) private var scenePhase

  init() {
    let sync = SyncComposition()
    _sync = State(initialValue: sync)
    _refresh = State(initialValue: RefreshEnvironment(container: sync.modelContainer))
    var arguments: [String] = []
    #if DEBUG
      arguments = ProcessInfo.processInfo.arguments
    #endif
    _firstRun = State(initialValue: FirstRunComposition(sync: sync, arguments: arguments))
  }

  var body: some Scene {
    WindowGroup {
      RootView(firstRun: firstRun, refresh: refresh)
        .localOnlyNotice(sync.controller)
        // Every window (several on macOS) activates; SyncLifecycle runs the work once.
        .onAppear { sync.lifecycle.activate() }
    }
    .modelContainer(sync.modelContainer)
    #if os(iOS)
      .onChange(of: scenePhase) { _, phase in
        if phase == .background { refresh.scheduleNextBackgroundRefresh() }
      }
    #endif
    #if os(macOS)
    Settings {
      SettingsView(refresh: refresh)
    }
    #endif
  }
}
