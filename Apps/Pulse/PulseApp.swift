import SwiftData
import SwiftUI

@main
struct PulseApp: App {
    @State private var refresh = RefreshEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(refresh: refresh)
        }
        .modelContainer(refresh.container)
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { refresh.scheduleNextBackgroundRefresh() }
        }
        #endif
    }
}
