import Foundation
@testable import SyncAvailability

// Linux-runnable stand-ins. `FakeEngine` mirrors the behaviour of SyncStore's `SyncEngine` that
// this layer relies on (captured edits stay pending until a push succeeds; a round fetches and
// pushes; rebaseline marks everything pending). The real engine is exercised against these same
// scenarios in `Tests/SyncStoreTests/SyncAvailabilityEngineTests.swift` (Apple platforms only).

struct RecordKey: Hashable, Sendable, CustomStringConvertible {
  var type: String
  var id: String
  var description: String { "\(type)/\(id)" }
}

struct FakeRecord: Equatable, Sendable {
  var payload: String
  var modifiedAt: Date
}

// MARK: - Fake iCloud: one private database per Apple ID

actor FakeCloud {
  private(set) var databases: [String: [RecordKey: FakeRecord]] = [:]

  func records(for accountID: String) -> [RecordKey: FakeRecord] {
    databases[accountID] ?? [:]
  }

  /// Last-writer-wins, like the `SyncTransport` merge contract.
  func push(_ records: [RecordKey: FakeRecord], accountID: String) {
    var db = databases[accountID] ?? [:]
    for (key, record) in records {
      if let existing = db[key], existing.modifiedAt > record.modifiedAt { continue }
      db[key] = record
    }
    databases[accountID] = db
  }
}

// MARK: - Account status

actor FakeAccountStatusProvider: CloudAccountStatusProviding {
  private(set) var status: CloudAccountStatus

  init(_ status: CloudAccountStatus) {
    self.status = status
  }

  func set(_ status: CloudAccountStatus) {
    self.status = status
  }

  func accountStatus() async -> CloudAccountStatus {
    status
  }
}

// MARK: - Fake engine (one per device)

@MainActor
final class FakeEngine: SyncRoundRunning {
  let cloud: FakeCloud
  let account: FakeAccountStatusProvider

  /// The device's local library (stand-in for SwiftData). Only the app writes here, plus
  /// remote changes applied by a sync round.
  private(set) var local: [RecordKey: FakeRecord] = [:]
  /// Last captured/merged state per record and whether the cloud may lack it.
  private var shadows: [RecordKey: FakeRecord] = [:]
  private var needsPush: Set<RecordKey> = []

  var networkUp = true
  var forcedFailure: SyncFailureKind?
  /// Thrown after the test gate opens, i.e. by a round that was already in flight (AUR-43).
  var failureAfterGate: SyncFailureKind?

  private(set) var rounds = 0
  private(set) var rebaselines = 0
  var failRebaseline = false

  private var gateClosed = false
  private var gateWaiters: [CheckedContinuation<Void, Never>] = []
  /// Rounds that got past the availability checks (i.e. would talk to iCloud).
  private(set) var roundsReachingCloud = 0

  init(cloud: FakeCloud, account: FakeAccountStatusProvider) {
    self.cloud = cloud
    self.account = account
  }

  // App-side local edit (no sync involved).
  func write(_ key: RecordKey, _ payload: String, at date: Date) {
    local[key] = FakeRecord(payload: payload, modifiedAt: date)
  }

  // MARK: SyncRoundRunning

  @discardableResult
  func captureLocalChanges() throws -> Int {
    var changed = 0
    for (key, record) in local where shadows[key] != record {
      shadows[key] = record
      needsPush.insert(key)
      changed += 1
    }
    return changed
  }

  func runSyncRound() async throws {
    rounds += 1
    try captureLocalChanges()
    guard networkUp else { throw SyncFailureKind.networkUnavailable }
    if let forcedFailure { throw forcedFailure }
    guard case .available(let accountID?) = await account.accountStatus() else {
      throw SyncFailureKind.accountUnavailable
    }

    roundsReachingCloud += 1
    if gateClosed {
      await withCheckedContinuation { gateWaiters.append($0) }
    }
    if let failureAfterGate { throw failureAfterGate }

    // Fetch + merge (LWW), then capture edits made while fetching, then push.
    for (key, remote) in await cloud.records(for: accountID) {
      if let mine = shadows[key], mine.modifiedAt >= remote.modifiedAt { continue }
      shadows[key] = remote
      local[key] = remote
    }
    try captureLocalChanges()
    let pending = Dictionary(uniqueKeysWithValues: needsPush.compactMap { key in shadows[key].map { (key, $0) } })
    await cloud.push(pending, accountID: accountID)
    for (key, pushed) in pending where shadows[key] == pushed {
      needsPush.remove(key)
    }
  }

  func pendingChangeCount() throws -> Int {
    needsPush.count
  }

  func prepareForDifferentAccount() throws {
    rebaselines += 1
    if failRebaseline { throw SyncFailureKind.other("rebaseline failed") }
    needsPush = Set(shadows.keys)
  }

  // MARK: Test gate

  func closeGate() { gateClosed = true }

  func openGate() {
    gateClosed = false
    let waiters = gateWaiters
    gateWaiters = []
    waiters.forEach { $0.resume() }
  }
}

// MARK: - Test clock

final class TestClock: @unchecked Sendable {
  private let lock = NSLock()
  private var current = Date(timeIntervalSince1970: 1_790_000_000)

  func now() -> Date {
    lock.lock()
    defer { lock.unlock() }
    return current
  }

  @discardableResult
  func tick() -> Date {
    lock.lock()
    defer { lock.unlock() }
    current = current.addingTimeInterval(1)
    return current
  }
}

// MARK: - Device

@MainActor
final class FakeDevice {
  let account: FakeAccountStatusProvider
  let engine: FakeEngine
  let persistence: any SyncAvailabilityPersisting
  let clock: TestClock
  private(set) var controller: SyncAvailabilityController

  init(
    cloud: FakeCloud,
    account status: CloudAccountStatus,
    clock: TestClock,
    persistence: any SyncAvailabilityPersisting = InMemorySyncAvailabilityPersistence()
  ) {
    let account = FakeAccountStatusProvider(status)
    self.account = account
    self.clock = clock
    self.persistence = persistence
    engine = FakeEngine(cloud: cloud, account: account)
    controller = SyncAvailabilityController(
      accountStatusProvider: account, engine: engine, persistence: persistence, now: { clock.now() }
    )
  }

  /// App relaunch: same local data, engine state and persisted availability state.
  func relaunch() async {
    let clock = self.clock
    controller = SyncAvailabilityController(
      accountStatusProvider: account,
      engine: engine,
      persistence: persistence,
      isNetworkReachable: engine.networkUp,
      now: { clock.now() }
    )
    await controller.start()
  }

  /// Local edit: write to the local store (always succeeds), then tell the controller.
  func write(_ type: String, _ id: String, _ payload: String) async {
    engine.write(RecordKey(type: type, id: id), payload, at: clock.tick())
    await controller.localChangesDidOccur()
  }

  func payload(_ type: String, _ id: String) -> String? {
    engine.local[RecordKey(type: type, id: id)]?.payload
  }

  func setNetwork(_ up: Bool) async {
    engine.networkUp = up
    await controller.setNetworkReachable(up)
  }

  /// Change the iCloud account and deliver the `CKAccountChanged` equivalent.
  func setAccount(_ status: CloudAccountStatus) async {
    await account.set(status)
    await controller.refreshAccountStatus()
  }
}
