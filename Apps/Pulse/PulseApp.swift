import SwiftUI
import SyncAvailabilityUI

@main
struct PulseApp: App {
  @State private var sync = SyncComposition()

  var body: some Scene {
    WindowGroup {
      ContentView()
        .localOnlyNotice(sync.controller)
        .task {
          await sync.controller.start()
          await sync.controller.monitorPlatformSignals()
        }
    }
    .modelContainer(sync.modelContainer)
  }
}
