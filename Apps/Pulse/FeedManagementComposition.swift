import FeedFetching
import FeedManagement
import FeedManagementLibrary
import Foundation
import RefreshCoordinator
import SwiftData
import SwiftUI
import SyncStore

/// Feed management wiring (AUR-51): one `LibraryManager` per session over the app's store. Writes
/// notify sync fire-and-forget (like first run) and new feeds get a `.feedsAdded` refresh on the
/// app's single coordinator; neither holds up a sheet. Each window / Settings sheet makes its own
/// `FeedManagementModel` (its own sheets) over the shared manager.
@MainActor
final class FeedManagementComposition {
  let library: LibraryManager
  /// Debug UI tests replace the system file picker with a canned file.
  private let pickOPML: FeedManagementModel.PickOPML?

  init(sync: SyncComposition, refresh: RefreshCoordinator) {
    let controller = sync.controller
    var transport: any HTTPTransport = URLSessionHTTPTransport()
    var pickOPML: FeedManagementModel.PickOPML?
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains(Self.stubArgument) {
        transport = StubLibraryTransport()
        pickOPML = { .success(StubLibraryTransport.opml) }
      }
    #endif
    self.pickOPML = pickOPML
    library = LibraryManager(
      context: sync.modelContainer.mainContext,
      client: FeedFetchingClient(transport: transport),
      // Owned by the coordinator, not a view: closing the sheet doesn't cancel it.
      refreshNewFeeds: { Task { _ = await refresh.refresh(.feedsAdded) } },
      didChangeLibrary: { Task { await controller.localChangesDidOccur() } })
  }

  func makeModel() -> FeedManagementModel {
    FeedManagementModel(library: library, pickOPML: pickOPML)
  }
}

#if DEBUG
  extension FeedManagementComposition {
    /// Serves canned feeds at `stub.pulse.test` and a canned OPML file instead of the network and
    /// the file picker (UI tests, QA). Pair with `-PulseInMemoryStore` for an empty library.
    static let stubArgument = "-PulseLibraryStub"
  }

  /// Offline feeds for `-PulseLibraryStub`:
  /// - `https://stub.pulse.test/feed.xml`: one RSS feed, "Stub Daily".
  /// - `https://stub.pulse.test/`: a page advertising two feeds ("Stub Posts", "Stub Comments").
  /// Anything else fails like an unknown host.
  private struct StubLibraryTransport: HTTPTransport {
    static let host = "stub.pulse.test"

    static let opml = Data(
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <opml version="2.0"><head><title>Stub</title></head><body>
        <outline text="Imported">
          <outline type="rss" text="Stub Imported A" xmlUrl="https://stub.pulse.test/imported-a.xml"/>
          <outline type="rss" text="Stub Imported B" xmlUrl="https://stub.pulse.test/imported-b.xml"/>
        </outline>
        <outline type="rss" text="Stub Daily" xmlUrl="https://stub.pulse.test/feed.xml"/>
      </body></opml>
      """.utf8)

    func data(for request: URLRequest) async throws -> HTTPTransportResponse {
      guard let url = request.url, url.host() == Self.host, let (body, type) = Self.body(path: url.path()) else {
        throw URLError(.cannotFindHost)
      }
      try await Task.sleep(for: .milliseconds(300))
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
      return HTTPTransportResponse(data: Data(body.utf8), response: response)
    }

    private static func body(path: String) -> (String, String)? {
      switch path {
      case "", "/":
        (
          """
          <html><head><title>Stub</title>
            <link rel="alternate" type="application/rss+xml" title="Stub Posts" href="/posts.xml">
            <link rel="alternate" type="application/rss+xml" title="Stub Comments" href="/comments.xml">
          </head><body></body></html>
          """, "text/html"
        )
      case "/feed.xml": (rss("Stub Daily"), "application/rss+xml")
      case "/posts.xml": (rss("Stub Posts"), "application/rss+xml")
      case "/comments.xml": (rss("Stub Comments"), "application/rss+xml")
      default: nil
      }
    }

    private static func rss(_ title: String) -> String {
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel><title>\(title)</title><link>https://stub.pulse.test/</link>
        <item><title>Hello</title><link>https://stub.pulse.test/hello</link><guid>\(title)-1</guid></item>
      </channel></rss>
      """
    }
  }
#endif

/// Settings → Feeds & Folders (AUR-51): every feed and folder plus OPML, in a sheet so it works the
/// same in the iPhone tab, the iPad/Mac detail column and the Mac Settings window.
struct FeedsAndFoldersSettingsSection: View {
  let feedManagement: FeedManagementComposition
  @State private var isPresented = false

  var body: some View {
    Section {
      Button {
        isPresented = true
      } label: {
        Label(FeedManagementCopy.manageTitle, systemImage: "list.bullet.indent")
      }
      .accessibilityIdentifier(FeedManagementAccessibilityID.manageLink)
    }
    .sheet(isPresented: $isPresented) {
      ManageLibrarySheet(model: feedManagement.makeModel()) { isPresented = false }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }
  }
}

/// Feeds & Folders over the live library: `@Query` re-reads after every write, so changes show at
/// once (no relaunch).
private struct ManageLibrarySheet: View {
  @State var model: FeedManagementModel
  let onDone: () -> Void
  @Query private var feeds: [Feed]
  @Query private var folders: [Folder]

  var body: some View {
    let library = ManagedLibrary(feeds: feeds, folders: folders)
    NavigationStack {
      FeedManagementView(model: model, library: library)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button(FeedManagementCopy.done, action: onDone)
              .accessibilityIdentifier(FeedManagementAccessibilityID.manageDone)
          }
        }
    }
    .feedManagementPresentations(model, library: library)
  }
}
