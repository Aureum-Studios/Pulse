import Foundation
import Testing
@testable import SyncAvailability

// AUR-43: OnboardingGate over a fake engine (runs on Linux).
@MainActor
final class PresenceFakeEngine: SyncRoundRunning, SubscriptionPresenceChecking {
  var cloudHasSubscriptions: Bool
  var failure: SyncFailureKind?
  private(set) var localHasSubscriptions = false
  private(set) var rounds = 0

  init(cloudHasSubscriptions: Bool, failure: SyncFailureKind? = nil) {
    self.cloudHasSubscriptions = cloudHasSubscriptions
    self.failure = failure
  }

  func captureLocalChanges() throws -> Int { 0 }
  func runSyncRound() async throws {
    rounds += 1
    if let failure { throw failure }
    localHasSubscriptions = localHasSubscriptions || cloudHasSubscriptions
  }
  func pendingChangeCount() throws -> Int { 0 }
  func prepareForDifferentAccount() throws {}
  func hasSubscriptions() throws -> Bool { localHasSubscriptions }
}

@MainActor
struct OnboardingGateTests {
  @Test
  func skipsOnboardingWhenSyncBringsDownSubscriptions() async {
    let engine = PresenceFakeEngine(cloudHasSubscriptions: true)
    #expect(await OnboardingGate.decide(using: engine) == .skipOnboarding)
    #expect(engine.rounds == 1)
  }

  @Test
  func showsOnboardingWhenCloudIsEmpty() async {
    let engine = PresenceFakeEngine(cloudHasSubscriptions: false)
    #expect(await OnboardingGate.decide(using: engine) == .showOnboarding)
  }

  @Test(arguments: [SyncFailureKind.networkUnavailable, .accountUnavailable, .other("boom")])
  func showsOnboardingWhenSyncCannotConfirm(_ failure: SyncFailureKind) async {
    let engine = PresenceFakeEngine(cloudHasSubscriptions: true, failure: failure)
    #expect(await OnboardingGate.decide(using: engine) == .showOnboarding)
  }
}
