import Foundation
import Testing
@testable import SyncAvailability

// AUR-43: OnboardingGate over fakes (runs on Linux).
@MainActor
final class FakeRoundConfirmer: SyncRoundConfirming {
  var failure: SyncFailureKind?
  /// What a successful round brings down from the cloud.
  var cloudHasSubscriptions: Bool
  let presence = FakePresence()
  private(set) var roundsRun = 0
  private var inFlight: Task<Void, any Error>?
  private var gateWaiters: [CheckedContinuation<Void, Never>] = []
  private var gateClosed = false

  init(cloudHasSubscriptions: Bool, failure: SyncFailureKind? = nil) {
    self.cloudHasSubscriptions = cloudHasSubscriptions
    self.failure = failure
  }

  /// Starts a round (like the launch round) that stays in flight until `openGate()`.
  func startHeldRound() -> Task<Void, any Error> {
    gateClosed = true
    let round = Task { try await self.runRound() }
    inFlight = round
    return round
  }

  func openGate() {
    gateClosed = false
    gateWaiters.forEach { $0.resume() }
    gateWaiters = []
  }

  func confirmSyncRound() async throws {
    if let inFlight { return try await inFlight.value }
    try await runRound()
  }

  private func runRound() async throws {
    roundsRun += 1
    defer { inFlight = nil }
    if gateClosed { await withCheckedContinuation { gateWaiters.append($0) } }
    if let failure { throw failure }
    if cloudHasSubscriptions { presence.local = true }
  }
}

@MainActor
final class FakePresence: SubscriptionPresenceChecking {
  var local = false
  func hasSubscriptions() throws -> Bool { local }
}

@MainActor
struct OnboardingGateTests {
  @Test
  func skipsOnboardingWhenSyncBringsDownSubscriptions() async {
    let rounds = FakeRoundConfirmer(cloudHasSubscriptions: true)
    #expect(await OnboardingGate.decide(rounds: rounds, presence: rounds.presence) == .skipOnboarding)
    #expect(rounds.roundsRun == 1)
  }

  @Test
  func showsOnboardingWhenCloudIsEmpty() async {
    let rounds = FakeRoundConfirmer(cloudHasSubscriptions: false)
    #expect(await OnboardingGate.decide(rounds: rounds, presence: rounds.presence) == .showOnboarding)
  }

  @Test(arguments: [SyncFailureKind.networkUnavailable, .accountUnavailable, .other("boom")])
  func showsOnboardingWhenSyncCannotConfirm(_ failure: SyncFailureKind) async {
    let rounds = FakeRoundConfirmer(cloudHasSubscriptions: true, failure: failure)
    #expect(await OnboardingGate.decide(rounds: rounds, presence: rounds.presence) == .showOnboarding)
  }

  @Test
  func overlappingRound_isJoined_notTreatedAsFailure() async throws {
    let rounds = FakeRoundConfirmer(cloudHasSubscriptions: true)
    let launchRound = rounds.startHeldRound()
    async let decision = OnboardingGate.decide(rounds: rounds, presence: rounds.presence)
    await Task.yield()
    rounds.openGate()
    #expect(await decision == .skipOnboarding)
    try await launchRound.value
    #expect(rounds.roundsRun == 1)
  }
}
