import SwiftUI

/// Placeholder root view — real Platform UI lands in later tickets. Hosts the refresh triggers:
/// launch, pull-to-refresh and (macOS) the timer while this window is open.
struct ContentView: View {
    let refresh: RefreshEnvironment

    var body: some View {
        List {}
            .refreshable {
                await refresh.coordinator.refresh(.pullToRefresh)
            }
            .task {
                await refresh.refreshOnLaunch()
            }
        #if os(macOS)
            .task {
                // Cancelled when the window closes.
                await refresh.windowTimerLoop().run()
            }
        #endif
    }
}
