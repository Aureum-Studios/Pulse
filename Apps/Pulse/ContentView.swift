import RefreshCoordinator
import SwiftUI

/// Placeholder root view — real Platform UI lands in later tickets. Hosts the refresh triggers:
/// pull-to-refresh and (macOS) the timer while this window is open.
struct ContentView: View {
    let refresh: RefreshEnvironment
    #if os(macOS)
    /// Read-only here; restarts the window timer when Settings changes the interval.
    @AppStorage(RefreshEnvironment.intervalKey) private var interval: RefreshInterval = .hourly
    #endif

    var body: some View {
        #if os(iOS)
        NavigationStack {
            feedList
                .toolbar {
                    NavigationLink {
                        SettingsView(refresh: refresh)
                    } label: {
                        Label("Settings", systemImage: "gear")
                    }
                }
        }
        #else
        feedList
        #endif
    }

    private var feedList: some View {
        List {}
            .accessibilityIdentifier("pulse.home")
            .refreshable {
                await refresh.coordinator.refresh(.pullToRefresh)
            }
        #if os(macOS)
            .task(id: interval) {
                // Cancelled when the window closes, and restarted when the interval changes.
                await refresh.windowTimerLoop().run()
            }
        #endif
    }
}
