import FeedFetching
import Foundation
import Onboarding
import OnboardingLibrary
import RefreshCoordinator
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
///
/// First-run refresh: when first run ends, one `.firstRunFinished` pass runs on the app's single
/// `RefreshCoordinator`, at most once per first run. `.onboardingDismissed` maps to
/// `FirstRunLibrary.onboardingDidFinish()`, which refreshes if first run added feeds or the
/// library isn't empty at that moment (the launch refresh ran against an emptier library, e.g.
/// sync delivered one after the gate timed out; AUR-74, AUR-79). `.skippedForExistingLibrary` maps to
/// `FirstRunLibrary.firstRunSkippedForExistingLibrary()`, which always refreshes (the launch
/// refresh may have run before sync delivered the feeds, which are in the store once the gate
/// confirmed them; AUR-79). The task is owned here (like `RefreshEnvironment`'s launch refresh),
/// not by a window's `.task`, so the window swapping to `ContentView` doesn't cancel it.
@MainActor
final class FirstRunComposition {
  let presentation: FirstRunPresentation
  let router: OnboardingRouter
  /// Holds the first-run refresh task started when first run ends (AUR-74, AUR-79); empty until then.
  private let newFeedsRefresh: TaskSlot

  init(sync: SyncComposition, refresh: RefreshCoordinator) {
    let store = UserDefaultsFirstRunCompletionStore(defaults: .standard)
    let library = Self.library(sync: sync, refresh: refresh)
    #if DEBUG
      let actions = Self.applyLaunchArguments(
        ProcessInfo.processInfo.arguments, store: store, actions: Self.libraryActions(library))
    #else
      let actions = Self.libraryActions(library)
    #endif
    let slot = TaskSlot()
    newFeedsRefresh = slot
    presentation = FirstRunPresentation(
      store: store,
      onFinished: { ending in
        slot.task = Task {
          await ending.route(
            onboardingDismissed: library.onboardingDidFinish,
            skippedForExistingLibrary: library.firstRunSkippedForExistingLibrary)
        }
      })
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

  private static func library(sync: SyncComposition, refresh: RefreshCoordinator) -> FirstRunLibrary {
    let controller = sync.controller
    return FirstRunLibrary(
      context: sync.modelContainer.mainContext,
      client: FeedFetchingClient(transport: URLSessionHTTPTransport()),
      refreshNewFeeds: { _ = await refresh.refresh(.firstRunFinished) },
      // Fire-and-forget, like every other local write: first run never waits for an iCloud round.
      // The controller coalesces overlapping notifications; local-only sessions keep them pending.
      didChangeLibrary: { Task { await controller.localChangesDidOccur() } })
  }

  private static func libraryActions(_ library: FirstRunLibrary) -> OnboardingActions {
    OnboardingActions(
      loadStarterCatalog: { try await BundledStarterCatalogProvider().loadCatalog() },
      subscribe: { try await library.subscribe($0) },
      importOPML: { _ = try await library.importOPML($0) })
  }
}

/// Holds a task started by a callback that is built before `self` exists.
@MainActor
private final class TaskSlot {
  var task: Task<Void, Never>?
}

#if DEBUG
  // Debug-only launch arguments (UI tests, QA). Release builds don't read them.
  extension FirstRunComposition {
    /// Forget that first run finished, so onboarding runs again.
    static let resetArgument = "-PulseResetFirstRun"
    /// `succeed` / `fail` replaces subscribe and OPML import with offline fakes that never touch
    /// the network or the library, and the OPML file picker with a canned file.
    static let stubArgument = "-PulseOnboardingStub"

    /// Applies the reset flag and returns the stub actions when asked for, else `actions`.
    fileprivate static func applyLaunchArguments(
      _ arguments: [String], store: UserDefaultsFirstRunCompletionStore, actions: OnboardingActions
    ) -> OnboardingActions {
      if arguments.contains(resetArgument) { store.reset() }
      return stubActions(arguments: arguments) ?? actions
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
