import FeedFetching
import Foundation
import Onboarding
import OnboardingLibrary
import StarterCatalog
import SwiftData
import SyncAvailability
import SyncStore

/// First-run onboarding wiring (AUR-70). Wiring only: the policy lives in `FirstRunPresentation`
/// (when to show / dismiss), `OnboardingGate` (AUR-43: skip when the library already has feeds
/// after a confirmed sync round), `OnboardingRouter` (ways in) and `FirstRunLibrary` (writes).
@MainActor
final class FirstRunComposition {
  /// Debug builds: forget that first run finished, so onboarding runs again (UI tests, QA).
  static let resetArgument = "-PulseResetFirstRun"
  /// Debug builds: `succeed` / `fail` replaces subscribe and OPML import with offline fakes that
  /// never touch the network or the library, and the OPML file picker with a canned file
  /// (UI journey tests).
  static let stubArgument = "-PulseOnboardingStub"

  let presentation: FirstRunPresentation
  let router: OnboardingRouter
  private let controller: SyncAvailabilityController
  private let container: ModelContainer

  init(sync: SyncComposition, arguments: [String]) {
    controller = sync.controller
    container = sync.modelContainer
    let store = UserDefaultsFirstRunCompletionStore(defaults: .standard)
    if arguments.contains(Self.resetArgument) { store.reset() }
    presentation = FirstRunPresentation(store: store)
    router = OnboardingRouter(
      model: presentation.model,
      actions: Self.stubActions(arguments: arguments) ?? Self.libraryActions(sync: sync))
  }

  /// Asks the gate once per process while undecided; no-op once decided.
  func resolve() async {
    let controller = controller
    let presence = LibrarySubscriptionPresence(context: container.mainContext)
    await presentation.resolve {
      await OnboardingGate.decide(rounds: controller, presence: presence) == .showOnboarding
    }
  }

  private static func libraryActions(sync: SyncComposition) -> OnboardingActions {
    let controller = sync.controller
    let library = FirstRunLibrary(
      context: sync.modelContainer.mainContext,
      client: FeedFetchingClient(transport: URLSessionHTTPTransport()),
      // Fire-and-forget, like every other local write: first run never waits for an iCloud round.
      // The controller coalesces overlapping notifications; local-only sessions keep them pending.
      didChangeLibrary: { Task { await controller.localChangesDidOccur() } })
    return OnboardingActions(
      loadStarterCatalog: { try await BundledStarterCatalogProvider().loadCatalog() },
      subscribe: { try await library.subscribe($0) },
      importOPML: { _ = try await library.importOPML($0) })
  }

  private static func stubActions(arguments: [String]) -> OnboardingActions? {
    #if DEBUG
      guard let index = arguments.firstIndex(of: stubArgument), index + 1 < arguments.count else { return nil }
      let succeed: Bool
      switch arguments[index + 1] {
      case "succeed": succeed = true
      case "fail": succeed = false
      default: return nil
      }
      struct StubFailure: Error {}
      @MainActor func work(_ delay: Duration) async throws {
        try await Task.sleep(for: delay)
        if !succeed { throw StubFailure() }
      }
      return OnboardingActions(
        loadStarterCatalog: { try await BundledStarterCatalogProvider().loadCatalog() },
        // Long enough for UI tests to observe progress: XCUITest waits for the sheet's dismiss
        // animation and the keyboard to settle (~2 s) before it queries again.
        subscribe: { _ in try await work(.seconds(3)) },
        importOPML: { _ in try await work(.seconds(3)) },
        pickOPML: { .success(Data("<opml version=\"2.0\"/>".utf8)) })
    #else
      return nil
    #endif
  }
}
