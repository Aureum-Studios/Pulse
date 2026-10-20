import Foundation
import Onboarding
import SwiftData
import SyncAvailability
import SyncStore

/// First-run onboarding wiring (AUR-70). Wiring only: the policy lives in `FirstRunPresentation`
/// (when to show / dismiss) and `OnboardingGate` (AUR-43: skip when the library already has feeds
/// after a confirmed sync round).
@MainActor
final class FirstRunComposition {
  /// Debug builds: forget that first run finished, so onboarding runs again (UI tests, QA).
  static let resetArgument = "-PulseResetFirstRun"

  let presentation: FirstRunPresentation
  private let controller: SyncAvailabilityController
  private let container: ModelContainer

  init(sync: SyncComposition, arguments: [String]) {
    controller = sync.controller
    container = sync.modelContainer
    let store = UserDefaultsFirstRunCompletionStore(defaults: .standard)
    if arguments.contains(Self.resetArgument) { store.reset() }
    presentation = FirstRunPresentation(store: store)
  }

  /// Asks the gate once per process while undecided; no-op once decided.
  func resolve() async {
    let controller = controller
    let presence = LibrarySubscriptionPresence(context: container.mainContext)
    await presentation.resolve {
      await OnboardingGate.decide(rounds: controller, presence: presence) == .showOnboarding
    }
  }
}
