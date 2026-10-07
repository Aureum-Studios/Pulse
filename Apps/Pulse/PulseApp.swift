import FeedFetching
import SwiftUI

@main
struct PulseApp: App {
    /// Keeps the FeedFetching module linked without presenting UI from it.
    private let _feedFetchingLink = HTTPDefaults.userAgent

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
