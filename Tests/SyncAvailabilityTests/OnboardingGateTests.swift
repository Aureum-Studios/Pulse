import Foundation
import Testing
@testable import SyncAvailability

// AUR-43: OnboardingGate through SyncAvailabilityController (the single round scheduler) over the
// fake engine/cloud. Runs on Linux.
@MainActor
final class FakeFeedPresence: SubscriptionPresenceChecking {
  let engine: FakeEngine
  init(_ engine: FakeEngine) { self.engine = engine }
  func hasSubscriptions() throws -> Bool { engine.local.keys.contains { $0.type == "Feed" } }
}

@MainActor
struct OnboardingGateTests {
  private let cloud = FakeCloud()
  private let clock = TestClock()

  /// Another device of Apple ID "A" that already subscribed to a feed.
  private func seedCloudWithFeed() async {
    let laptop = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    await laptop.controller.start()
    await laptop.write("Feed", "f1", "existing")
  }

  private func decide(_ device: FakeDevice) async -> OnboardingDecision {
    await OnboardingGate.decide(rounds: device.controller, presence: FakeFeedPresence(device.engine))
  }

  @Test
  func skipsOnboardingWhenSyncBringsDownSubscriptions_evenBeforeStart() async {
    await seedCloudWithFeed()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    #expect(await decide(phone) == .skipOnboarding)
    #expect(phone.controller.lastFailure == nil)
    #expect(phone.controller.lastSuccessfulSync != nil)
  }

  @Test
  func showsOnboardingWhenCloudIsEmpty() async {
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    await phone.controller.start()
    #expect(await decide(phone) == .showOnboarding)
  }

  @Test
  func showsOnboardingWhenSyncCannotConfirm() async {
    await seedCloudWithFeed()
    let offline = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    offline.engine.networkUp = false
    #expect(await decide(offline) == .showOnboarding)

    let signedOut = FakeDevice(cloud: cloud, account: .noAccount, clock: clock)
    await signedOut.controller.start()
    #expect(await decide(signedOut) == .showOnboarding)
    #expect(signedOut.engine.rounds == 0)

    let failing = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    failing.engine.forcedFailure = .other("boom")
    #expect(await decide(failing) == .showOnboarding)
  }

  @Test
  func gateJoinsLaunchPassAlreadyRunning() async throws {
    await seedCloudWithFeed()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    phone.engine.closeGate()
    let launch = Task { await phone.controller.start() }
    try await eventually { phone.engine.roundsReachingCloud == 1 }

    async let decision = decide(phone)
    await Task.yield()
    phone.engine.openGate()
    #expect(await decision == .skipOnboarding)
    await launch.value
    #expect(phone.engine.rounds == 1)
    #expect(phone.controller.lastFailure == nil)
  }

  /// Reviewer probe P5 (r2): the gate starts the pass, then the launch `start()`, `syncNow()` and an
  /// edit arrive while it runs. None may fail with "already in progress", and the extra pass they
  /// asked for must still run (the edit reaches the cloud without another trigger).
  @Test
  func p5_launchAndEditsDuringGatePass_areNotFailures_andNoPassIsDropped() async throws {
    await seedCloudWithFeed()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    phone.engine.closeGate()
    let gate = Task { await decide(phone) }
    try await eventually { phone.engine.roundsReachingCloud == 1 }

    await phone.controller.start()
    await phone.controller.syncNow()
    await phone.write("Feed", "f2", "added during gate pass")
    #expect(phone.engine.roundsReachingCloud == 1)
    #expect(phone.controller.lastFailure == nil)

    phone.engine.openGate()
    #expect(await gate.value == .skipOnboarding)
    #expect(phone.controller.lastFailure == nil)
    #expect(phone.controller.lastSuccessfulSync != nil)
    #expect(phone.engine.roundsReachingCloud == 2)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(await cloud.records(for: "A")[RecordKey(type: "Feed", id: "f2")]?.payload == "added during gate pass")
  }

  /// r3 B1: a confirm that joins a running pass gets that pass's failure, not success.
  @Test
  func joinedPassThatFails_throwsItsFailure_andGateShowsOnboarding() async throws {
    await seedCloudWithFeed()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    phone.engine.closeGate()
    let launch = Task { await phone.controller.start() }
    try await eventually { phone.engine.roundsReachingCloud == 1 }
    phone.engine.failureAfterGate = .other("launch round failed")

    let confirm = Task { () -> SyncFailureKind? in
      do { try await phone.controller.confirmSyncRound(); return nil } catch { return error as? SyncFailureKind }
    }
    let gate = Task { await decide(phone) }
    try await eventually { phone.controller.joinedWaiterCount == 2 }
    phone.engine.openGate()
    #expect(await confirm.value == .other("launch round failed"))
    #expect(await gate.value == .showOnboarding)
    await launch.value
    #expect(phone.engine.rounds == 1)
  }

  /// r3 B2: a pass that starts while confirm awaits the account status (before `start()`) is
  /// joined: confirm waits for it and reports its outcome, never running a second round.
  @Test
  func passStartedWhileConfirmAwaitsAccountStatus_isJoined() async throws {
    await seedCloudWithFeed()
    let account = FakeAccountStatusProvider(.available(accountID: "A"))
    let blocking = BlockingAccountStatusProvider(account)
    let engine = FakeEngine(cloud: cloud, account: account)
    let controller = SyncAvailabilityController(accountStatusProvider: blocking, engine: engine)

    let confirm = Task { () -> SyncFailureKind? in
      do { try await controller.confirmSyncRound(); return nil } catch { return error as? SyncFailureKind }
    }
    try await eventually { await blocking.waiting == 1 }
    engine.closeGate()
    let launch = Task { await controller.start() }  // not blocked: only the first call blocks
    try await eventually { engine.roundsReachingCloud == 1 }
    engine.failureAfterGate = .other("launch round failed")

    await blocking.release()
    for _ in 0..<50 { await Task.yield() }
    engine.openGate()
    #expect(await confirm.value == .other("launch round failed"))
    await launch.value
    #expect(engine.rounds == 1)
  }

  /// r4 B3: round 1 of a pass succeeds, an edit asks for round 2, and round 2 fails. A confirm
  /// that joined the pass must still succeed: a round was confirmed (success wins).
  @Test
  func joinedPassWhoseSecondRoundFails_stillConfirms() async throws {
    await seedCloudWithFeed()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    phone.engine.closeGate()
    let launch = Task { await phone.controller.start() }
    try await eventually { phone.engine.roundsReachingCloud == 1 }

    let confirm = Task { () -> SyncFailureKind? in
      do { try await phone.controller.confirmSyncRound(); return nil } catch { return error as? SyncFailureKind }
    }
    let gate = Task { await decide(phone) }
    try await eventually { phone.controller.joinedWaiterCount == 2 }
    await phone.write("Feed", "f2", "edit asks for round 2")
    phone.engine.forcedFailure = .other("round 2 failed")  // checked when round 2 starts
    phone.engine.openGate()

    #expect(await confirm.value == nil)
    #expect(await gate.value == .skipOnboarding)
    await launch.value
    #expect(phone.engine.rounds == 2)
    #expect(phone.controller.lastFailure == .other("round 2 failed"))
  }

  /// r4 B4: sign-out while a pass is in flight, then an edit. Must not enter a second pass (no
  /// precondition crash); the state reflects the sign-out, the edit is kept, and it is in the cloud
  /// after sign-in.
  @Test
  func signOutMidPassThenEdit_doesNotCrash_andEditSyncsAfterSignIn() async throws {
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock)
    phone.engine.closeGate()
    let launch = Task { await phone.controller.start() }
    try await eventually { phone.engine.roundsReachingCloud == 1 }

    await phone.account.set(.noAccount)
    await phone.controller.refreshAccountStatus()
    await phone.write("Feed", "f1", "edited while signed out")
    await phone.controller.syncNow()
    #expect(phone.controller.state == .signedOut)
    #expect(phone.engine.roundsReachingCloud == 1)

    phone.engine.openGate()
    await launch.value
    #expect(phone.controller.state == .signedOut)
    #expect(phone.engine.roundsReachingCloud == 1)  // the pass did not run another round
    #expect(phone.payload("Feed", "f1") == "edited while signed out")

    await phone.account.set(.available(accountID: "A"))
    await phone.controller.refreshAccountStatus()
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(await cloud.records(for: "A")[RecordKey(type: "Feed", id: "f1")]?.payload == "edited while signed out")
  }
}

/// Blocks the first `accountStatus()` call until `release()`; later calls answer immediately.
actor BlockingAccountStatusProvider: CloudAccountStatusProviding {
  private let inner: FakeAccountStatusProvider
  private var blockedOnce = false
  private var continuation: CheckedContinuation<Void, Never>?
  private(set) var waiting = 0

  init(_ inner: FakeAccountStatusProvider) { self.inner = inner }

  func accountStatus() async -> CloudAccountStatus {
    if !blockedOnce {
      blockedOnce = true
      waiting += 1
      await withCheckedContinuation { continuation = $0 }
    }
    return await inner.accountStatus()
  }

  func release() {
    continuation?.resume()
    continuation = nil
  }
}
