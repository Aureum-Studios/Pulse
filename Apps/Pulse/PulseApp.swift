import SwiftData
import SwiftUI
import SyncAvailabilityUI

@main
struct PulseApp: App {
  @State private var sync = SyncComposition()

  var body: some Scene {
    WindowGroup {
      ContentView()
        .localOnlyNotice(sync.controller)
        // Every window (several on macOS) activates; SyncLifecycle runs the work once.
        .onAppear { sync.lifecycle.activate() }
    }
    .modelContainer(sync.modelContainer)
  }
}
