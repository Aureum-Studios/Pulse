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
///
/// The first-run decision is launch-scoped: `init` starts it once per `AppSession` (at launch, or
/// after Try Again on the data-load error screen, AUR-72), like the launch refresh, not in a
/// window's `.task`, so a second window (macOS) or a re-created view never asks again or cancels
/// the shared sync round.
@MainActor
final class FirstRunComposition {
  let presentation: FirstRunPresentation
  let router: OnboardingRouter

  init(sync: SyncComposition) {
    let store = UserDefaultsFirstRunCompletionStore(defaults: .standard)
    var actions = Self.libraryActions(sync: sync)
    #if DEBUG
      Self.applyLaunchArguments(ProcessInfo.processInfo.arguments, store: store, actions: &actions)
    #endif
    presentation = FirstRunPresentation(store: store)
    router = OnboardingRouter(model: presentation.model, actions: actions)

    let presentation = presentation
    let controller = sync.controller
    let presence = LibrarySubscriptionPresence(context: sync.modelContainer.mainContext)
    // Capped at FirstRunPresentation.decisionTimeout; no-op when first run finished before.
    Task {
      await presentation.resolve {
        await OnboardingGate.decide(rounds: controller, presence: presence) == .showOnboarding
      }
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
}

#if DEBUG
  // Debug-only launch arguments (UI tests, QA). Release builds don't read them.
  extension FirstRunComposition {
    /// Forget that first run finished, so onboarding runs again.
    static let resetArgument = "-PulseResetFirstRun"
    /// `succeed` / `fail` replaces subscribe and OPML import with offline fakes that never touch
    /// the network or the library, and the OPML file picker with a canned file.
    static let stubArgument = "-PulseOnboardingStub"

    fileprivate static func applyLaunchArguments(
      _ arguments: [String], store: UserDefaultsFirstRunCompletionStore, actions: inout OnboardingActions
    ) {
      if arguments.contains(resetArgument) { store.reset() }
      if let stub = stubActions(arguments: arguments) { actions = stub }
    }

    private static func stubActions(arguments: [String]) -> OnboardingActions? {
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
    }
  }
#endif
