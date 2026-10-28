import Foundation
import Testing
@testable import SyncAvailability

/// SPEC Testing Decisions → SyncStore seam: "Works with sync unavailable (signed out or no
/// iCloud) without data loss, and resumes when sync returns." Several devices, each with a local
/// library, sharing a fake iCloud with one private database per Apple ID.
@MainActor
struct SyncUnavailableResumeTests {
  let cloud = FakeCloud()
  let clock = TestClock()

  private func makeDevice(_ status: CloudAccountStatus) async -> FakeDevice {
    let device = FakeDevice(cloud: cloud, account: status, clock: clock)
    await device.controller.start()
    return device
  }

  private func cloudPayload(_ accountID: String, _ type: String, _ id: String) async -> String? {
    await cloud.records(for: accountID)[RecordKey(type: type, id: id)]?.payload
  }

  // MARK: Offline (story 108)

  @Test
  func offline_localWritesSucceed_stayPending_andSyncOnReconnect() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    let mac = await makeDevice(.available(accountID: "A"))
    #expect(phone.controller.state == .available)

    await phone.setNetwork(false)
    #expect(phone.controller.state == .offline)
    let roundsWhileOnline = phone.engine.rounds

    await phone.write("Feed", "https://example.com/feed.xml", "Example")
    await phone.write("Folder", "news", "News")
    await phone.write("ItemState", "item-1", "read")

    // Fully usable offline; no sync attempted; status is informational only.
    #expect(phone.payload("Feed", "https://example.com/feed.xml") == "Example")
    #expect(phone.engine.local.count == 3)
    #expect(phone.engine.rounds == roundsWhileOnline)
    #expect(await cloud.records(for: "A").isEmpty)
    let status = phone.controller.status
    #expect(status.message == .offline)
    #expect(status.isBlocking == false)
    #expect(status.pendingChangeCount == 3)

    await phone.setNetwork(true)
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(phone.controller.lastSuccessfulSync != nil)
    #expect(await cloud.records(for: "A").count == 3)

    await mac.controller.syncNow()
    #expect(mac.payload("Folder", "news") == "News")
    #expect(mac.payload("ItemState", "item-1") == "read")
  }

  @Test
  func engineReportsNetworkFailure_showsOfflineKeepsPending_thenRetrySucceeds() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    // Reachability monitor says "up", but CloudKit can't be reached.
    phone.engine.networkUp = false

    await phone.write("Feed", "f1", "One")
    #expect(phone.controller.state == .offline)
    #expect(phone.controller.lastFailure == .networkUnavailable)
    #expect(phone.controller.pendingChangeCount == 1)
    #expect(phone.payload("Feed", "f1") == "One")

    phone.engine.networkUp = true
    await phone.controller.syncNow()
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(phone.controller.lastFailure == nil)
    #expect(await cloudPayload("A", "Feed", "f1") == "One")
  }

  // MARK: No iCloud / iCloud unavailable (story 11)

  @Test
  func neverSignedIn_appWorksFullyLocally_andExplainsSyncIsOff() async throws {
    let phone = await makeDevice(.noAccount)

    await phone.write("Feed", "f1", "One")
    await phone.write("Settings", "default", "textSize=1.25")

    #expect(phone.engine.local.count == 2)
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.status.message == .neverSignedIn)
    #expect(phone.controller.status.severity == .info)
    #expect(phone.controller.status.isBlocking == false)
    #expect(phone.controller.lastTransition == nil)
    #expect(phone.engine.rounds == 0)
    #expect(phone.controller.pendingChangeCount == 2)
  }

  @Test
  func firstICloudSignIn_pushesLibraryBuiltLocally() async throws {
    let phone = await makeDevice(.noAccount)
    await phone.write("Feed", "f1", "One")
    await phone.write("Folder", "news", "News")

    await phone.setAccount(.available(accountID: "A"))

    #expect(phone.controller.lastTransition == .signedIn(accountID: "A"))
    #expect(phone.engine.rebaselines == 0)
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(await cloud.records(for: "A").count == 2)
    #expect(phone.engine.local.count == 2)
  }

  @Test
  func iCloudTemporarilyUnavailable_keepsLocalWorking_andResumesWhenItReturns() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    let mac = await makeDevice(.available(accountID: "A"))

    await phone.setAccount(.temporarilyUnavailable)
    #expect(phone.controller.state == .iCloudUnavailable(.temporarilyUnavailable))
    #expect(phone.controller.status.message == .temporarilyUnavailable)
    #expect(phone.controller.status.isBlocking == false)

    await phone.write("ItemState", "item-9", "starred")
    #expect(phone.payload("ItemState", "item-9") == "starred")
    #expect(await cloud.records(for: "A").isEmpty)

    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.lastTransition == .sameAccountReturned(accountID: "A"))
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(phone.engine.rebaselines == 0)

    await mac.controller.syncNow()
    #expect(mac.payload("ItemState", "item-9") == "starred")
  }

  @Test
  func accountUnavailableFromCloudKit_pausesUntilAccountRefresh() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    phone.engine.forcedFailure = .accountUnavailable

    await phone.write("Feed", "f1", "One")
    #expect(phone.controller.state == .iCloudUnavailable(.temporarilyUnavailable))
    #expect(phone.controller.pendingChangeCount == 1)
    let roundsAfterFailure = phone.engine.rounds

    // Further local edits don't hammer CloudKit while paused.
    await phone.write("Feed", "f2", "Two")
    #expect(phone.engine.rounds == roundsAfterFailure)
    #expect(phone.controller.pendingChangeCount == 2)

    phone.engine.forcedFailure = nil
    await phone.controller.refreshAccountStatus()
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(await cloud.records(for: "A").count == 2)
  }

  // MARK: Sign-out (story 111)

  @Test
  func signOut_neverDeletesLocalData_keepsWorking_andResumesOnSameAccount() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    let mac = await makeDevice(.available(accountID: "A"))
    await phone.write("Feed", "f1", "One")
    await phone.write("Folder", "news", "News")
    await phone.write("ItemState", "item-1", "saved")
    let beforeSignOut = phone.engine.local
    #expect(beforeSignOut.count == 3)

    await phone.setAccount(.noAccount)

    #expect(phone.controller.lastTransition == .signedOut(previousAccountID: "A"))
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.status.message == .signedOut)
    #expect(phone.controller.status.severity == .warning)
    #expect(phone.controller.status.isBlocking == false)
    #expect(phone.engine.local == beforeSignOut)
    #expect(phone.engine.rebaselines == 0)
    #expect(await cloud.records(for: "A").count == 3)

    await phone.write("ItemState", "item-2", "read")
    await phone.write("Feed", "f1", "One (renamed)")
    #expect(phone.engine.local.count == 4)
    #expect(phone.controller.pendingChangeCount == 2)

    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.lastTransition == .sameAccountReturned(accountID: "A"))
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(phone.engine.rebaselines == 0)
    #expect(phone.engine.local.count == 4)

    await mac.controller.syncNow()
    #expect(mac.payload("Feed", "f1") == "One (renamed)")
    #expect(mac.payload("ItemState", "item-2") == "read")
  }

  @Test
  func differentAccountAfterSignOut_keepsLocalLibrary_andMergesIntoNewAccount() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    await phone.write("Feed", "f1", "One")
    await phone.write("Folder", "news", "News")
    let library = phone.engine.local

    await phone.setAccount(.noAccount)
    await phone.setAccount(.available(accountID: "B"))

    #expect(phone.controller.lastTransition == .switchedAccounts(from: "A", to: "B"))
    #expect(phone.engine.rebaselines == 1)
    #expect(phone.engine.local == library)
    #expect(await cloud.records(for: "B").count == 2)
    #expect(await cloud.records(for: "A").count == 2)
    #expect(phone.controller.lastKnownAccountID == "B")
    #expect(phone.controller.state == .available)
  }

  @Test
  func failedRebaseline_isRetried_andNeverSyncsIntoNewAccountOnStaleState() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    await phone.write("Feed", "f1", "One")
    phone.engine.failRebaseline = true

    await phone.setAccount(.available(accountID: "B"))
    #expect(phone.engine.rebaselines == 1)
    #expect(phone.controller.lastKnownAccountID == "A")
    #expect(await cloud.records(for: "B").isEmpty)
    #expect(phone.engine.local.count == 1)

    phone.engine.failRebaseline = false
    await phone.controller.syncNow()
    #expect(phone.engine.rebaselines == 2)
    #expect(phone.controller.lastKnownAccountID == "B")
    #expect(await cloud.records(for: "B").count == 1)
  }

  @Test
  func signedOutState_survivesRelaunch_andResumesAsSameAccount() async throws {
    let persistence = InMemorySyncAvailabilityPersistence()
    let phone = FakeDevice(cloud: cloud, account: .available(accountID: "A"), clock: clock, persistence: persistence)
    await phone.controller.start()
    await phone.write("Feed", "f1", "One")

    await phone.setAccount(.noAccount)
    await phone.write("ItemState", "item-1", "starred")

    await phone.relaunch()
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.status.message == .signedOut)  // Not "never signed in".
    #expect(phone.controller.pendingChangeCount == 1)
    #expect(phone.engine.local.count == 2)

    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.lastTransition == .sameAccountReturned(accountID: "A"))
    #expect(phone.engine.rebaselines == 0)
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(await cloudPayload("A", "ItemState", "item-1") == "starred")
  }

  // MARK: Robustness

  @Test
  func editDuringInFlightRound_triggersAnotherRound_andIsNotLost() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    phone.engine.closeGate()
    let roundsBefore = phone.engine.roundsReachingCloud

    let first = Task { await phone.write("Feed", "f1", "v1") }
    try await eventually { phone.engine.roundsReachingCloud == roundsBefore + 1 }
    #expect(phone.controller.state == .resuming)
    #expect(phone.controller.status.message == .syncing)

    // Edit while the round is in flight: it must not start a concurrent round, and the
    // controller must run another round right after instead of waiting for the next trigger.
    await phone.write("Feed", "f1", "v2")
    #expect(phone.engine.roundsReachingCloud == roundsBefore + 1)

    phone.engine.openGate()
    await first.value

    #expect(phone.engine.roundsReachingCloud == roundsBefore + 2)
    #expect(phone.payload("Feed", "f1") == "v2")
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(phone.controller.state == .available)
    #expect(await cloudPayload("A", "Feed", "f1") == "v2")
  }

  @Test
  func platformSignalStreams_driveOfflineAndResume() async throws {
    let phone = await makeDevice(.available(accountID: "A"))
    let (accountChanges, accountContinuation) = AsyncStream<Void>.makeStream()
    let (reachability, reachabilityContinuation) = AsyncStream<Bool>.makeStream()
    let monitorTask = Task {
      await phone.controller.monitor(accountChanges: accountChanges, reachability: reachability)
    }

    phone.engine.networkUp = false
    reachabilityContinuation.yield(false)
    try await eventually { phone.controller.state == .offline }

    await phone.write("Feed", "f1", "One")
    phone.engine.networkUp = true
    reachabilityContinuation.yield(true)
    try await eventually { phone.controller.state == .available && phone.controller.pendingChangeCount == 0 }

    await phone.account.set(.noAccount)
    accountContinuation.yield()
    try await eventually { phone.controller.state == .signedOut }
    #expect(phone.engine.local.count == 1)

    accountContinuation.finish()
    reachabilityContinuation.finish()
    await monitorTask.value
  }
}

/// Polls `condition` on the MainActor until it holds.
///
/// `timeout` is a hang guard, not a latency assertion. Every condition awaited here is reached
/// deterministically once the queued MainActor work runs, but on Apple platforms `swift test` runs all
/// test targets in one process, so these waits share the MainActor with the SwiftData-heavy SyncStore
/// suites and stretch with that contention (from ~6 ms alone to hundreds of ms under load). Keep the
/// default generous; a failure means the condition never became true, and `sourceLocation` points
/// at the awaiting call site.
///
/// `clock` exists so EventuallyHelperTests can pin the poll-then-stop contract on a clock it controls;
/// real call sites keep the default `ContinuousClock`.
@MainActor
func eventually(
  timeout: Duration = .seconds(10),
  clock: some Clock<Duration> = ContinuousClock(),
  sourceLocation: SourceLocation = #_sourceLocation,
  _ condition: @MainActor () async -> Bool
) async throws {
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if await condition() { return }
    try await clock.sleep(for: .milliseconds(5))
  }
  // One last look, so a poll starved past the deadline can't fail a condition that now holds.
  if await condition() { return }
  Issue.record("Condition not met within \(timeout)", sourceLocation: sourceLocation)
}
