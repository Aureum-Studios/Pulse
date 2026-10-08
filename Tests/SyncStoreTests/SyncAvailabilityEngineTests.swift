import Foundation
import SwiftData
import SyncAvailability
import Testing
@testable import SyncStore

/// AUR-26 through the real `SyncEngine`: in-memory SwiftData per device, AUR-22's
/// `FakeSyncTransport` as each Apple ID's private database, and `SyncAvailabilityController`
/// gating sync on account + network. "Works with sync unavailable (signed out or no iCloud)
/// without data loss, and resumes when sync returns."
@MainActor
struct SyncAvailabilityEngineTests {
  private let feedURL = "https://example.com/feed.xml"
  private let clock = TestClock()
  private let accounts = FakeICloudAccounts()

  private func device(_ id: String, _ account: CloudAccountStatus) async throws -> AvailabilityDevice {
    let device = try AvailabilityDevice(id, accounts: accounts, account: account, clock: clock)
    await device.controller.start()
    return device
  }

  /// Subscribes to a feed, files it into a folder, marks an item read, and changes settings.
  private func buildLibrary(on device: AvailabilityDevice) async throws {
    let feed = Feed(normalizedURL: feedURL, title: "Example")
    device.context.insert(feed)
    let folder = Folder(id: "folder-news", name: "News")
    folder.feeds.append(feed)
    device.context.insert(folder)
    let state = ItemState(itemID: "\(feedURL)|guid-1")
    state.markRead(at: clock.now)
    device.context.insert(state)
    let settings = try SyncStoreSchema.settings(in: device.context)
    settings.textSize = 1.25
    try device.context.save()
    await device.controller.localChangesDidOccur()
  }

  @Test
  func signOut_keepsEveryLocalModel_editsKeepWorking_andSameAccountResumes() async throws {
    let phone = try await device("phone", .available(accountID: "A"))
    let mac = try await device("mac", .available(accountID: "A"))
    try await buildLibrary(on: phone)
    #expect(phone.controller.pendingChangeCount == 0)
    let library = try phone.librarySummary()

    clock.advance()
    await phone.setAccount(.noAccount)
    #expect(phone.controller.lastTransition == .signedOut(previousAccountID: "A"))
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.status.message == .signedOut)
    #expect(phone.controller.status.isBlocking == false)
    #expect(try phone.librarySummary() == library)

    // Still fully usable while signed out.
    let feed = try #require(try phone.feed(feedURL))
    feed.customTitle = "Renamed while signed out"
    try phone.context.save()
    await phone.controller.localChangesDidOccur()
    #expect(phone.controller.pendingChangeCount > 0)
    #expect(try phone.feed(feedURL)?.customTitle == "Renamed while signed out")

    clock.advance()
    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.lastTransition == .sameAccountReturned(accountID: "A"))
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)

    await mac.controller.syncNow()
    #expect(try mac.feed(feedURL)?.customTitle == "Renamed while signed out")
    #expect(try mac.librarySummary() == phone.librarySummary())
  }

  @Test
  func offline_editsStayPending_andPushOnReconnect() async throws {
    let phone = try await device("phone", .available(accountID: "A"))
    let mac = try await device("mac", .available(accountID: "A"))

    await phone.setNetwork(false)
    try await buildLibrary(on: phone)
    #expect(phone.controller.state == .offline)
    #expect(phone.controller.status.message == .offline)
    #expect(phone.controller.pendingChangeCount > 0)
    #expect(try phone.feed(feedURL)?.title == "Example")

    await mac.controller.syncNow()
    #expect(try mac.feed(feedURL) == nil)

    await phone.setNetwork(true)
    #expect(phone.controller.state == .available)
    #expect(phone.controller.pendingChangeCount == 0)

    await mac.controller.syncNow()
    #expect(try mac.librarySummary() == phone.librarySummary())
  }

  @Test
  func neverSignedIn_worksLocally_thenFirstSignInPushesLibrary() async throws {
    let phone = try await device("phone", .noAccount)
    try await buildLibrary(on: phone)
    #expect(phone.controller.state == .signedOut)
    #expect(phone.controller.status.message == .neverSignedIn)
    #expect(phone.controller.pendingChangeCount > 0)
    let library = try phone.librarySummary()

    await phone.setAccount(.available(accountID: "A"))
    #expect(phone.controller.lastTransition == .signedIn(accountID: "A"))
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(try phone.librarySummary() == library)

    let mac = try await device("mac", .available(accountID: "A"))
    #expect(try mac.librarySummary() == library)
  }

  @Test
  func differentAccount_keepsLocalLibrary_andMergesItIntoTheNewAccount() async throws {
    let phone = try await device("phone", .available(accountID: "A"))
    try await buildLibrary(on: phone)
    let library = try phone.librarySummary()

    await phone.setAccount(.noAccount)
    clock.advance()
    await phone.setAccount(.available(accountID: "B"))

    #expect(phone.controller.lastTransition == .switchedAccounts(from: "A", to: "B"))
    #expect(phone.controller.pendingChangeCount == 0)
    #expect(try phone.librarySummary() == library)
    // Without the rebaseline the shadows say "already pushed" and B would stay empty.
    #expect(try await accounts.database(for: "B").records(of: .feed).count == 1)
    #expect(try await accounts.database(for: "A").records(of: .feed).count == 1)

    let laptop = try await device("laptop", .available(accountID: "B"))
    #expect(try laptop.librarySummary() == library)
  }
}

// MARK: - Fakes

/// Fake iCloud: one `FakeSyncTransport` (private database) per Apple ID.
actor FakeICloudAccounts {
  private var databases: [String: FakeSyncTransport] = [:]

  func database(for accountID: String) -> FakeSyncTransport {
    if let existing = databases[accountID] { return existing }
    let database = FakeSyncTransport()
    databases[accountID] = database
    return database
  }
}

/// One device's view of iCloud: the signed-in account and whether the network is up. Serves the
/// engine (as its `SyncTransport`) and the availability layer (as its account status source).
actor DeviceICloud: SyncTransport, CloudAccountStatusProviding {
  private let accounts: FakeICloudAccounts
  private var status: CloudAccountStatus
  private var networkUp = true

  init(accounts: FakeICloudAccounts, status: CloudAccountStatus) {
    self.accounts = accounts
    self.status = status
  }

  func setStatus(_ status: CloudAccountStatus) { self.status = status }
  func setNetworkUp(_ up: Bool) { networkUp = up }

  func accountStatus() async -> CloudAccountStatus { status }

  private func database() async throws -> FakeSyncTransport {
    guard networkUp else { throw SyncFailureKind.networkUnavailable }
    guard case .available(let accountID?) = status else { throw SyncFailureKind.accountUnavailable }
    return await accounts.database(for: accountID)
  }

  func push(_ records: [SyncRecord]) async throws {
    let database = try await database()
    try await database.push(records)
  }

  func fetchChanges(since token: SyncChangeToken?) async throws -> SyncChangeSet {
    let database = try await database()
    return try await database.fetchChanges(since: token)
  }
}

@MainActor
final class AvailabilityDevice {
  let container: ModelContainer
  let context: ModelContext
  let engine: SyncEngine
  let icloud: DeviceICloud
  let controller: SyncAvailabilityController

  init(_ deviceID: String, accounts: FakeICloudAccounts, account: CloudAccountStatus, clock: TestClock) throws {
    container = try SyncStoreSchema.makeModelContainer(inMemory: true)
    context = ModelContext(container)
    icloud = DeviceICloud(accounts: accounts, status: account)
    engine = SyncEngine(context: context, transport: icloud, deviceID: deviceID, now: { clock.now })
    controller = SyncAvailabilityController(
      accountStatusProvider: icloud, engine: engine, now: { clock.now }
    )
  }

  func setAccount(_ status: CloudAccountStatus) async {
    await icloud.setStatus(status)
    await controller.refreshAccountStatus()
  }

  func setNetwork(_ up: Bool) async {
    await icloud.setNetworkUp(up)
    await controller.setNetworkReachable(up)
  }

  func feed(_ url: String) throws -> Feed? {
    try context.fetch(FetchDescriptor<Feed>()).first { $0.normalizedURL == url }
  }

  /// Everything the user would lose on a wipe, as comparable text.
  func librarySummary() throws -> String {
    var lines: [String] = []
    for feed in try context.fetch(FetchDescriptor<Feed>(sortBy: [SortDescriptor(\.normalizedURL)])) {
      let folders = feed.folders.map(\.name).sorted().joined(separator: ",")
      lines.append("feed \(feed.normalizedURL) \(feed.title ?? "-") \(feed.customTitle ?? "-") [\(folders)]")
    }
    for folder in try context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.id)])) {
      lines.append("folder \(folder.id) \(folder.name)")
    }
    for state in try context.fetch(FetchDescriptor<ItemState>(sortBy: [SortDescriptor(\.itemID)])) {
      lines.append("state \(state.itemID) r=\(state.isRead) s=\(state.isStarred) l=\(state.isSavedForLater)")
    }
    for settings in try context.fetch(FetchDescriptor<Settings>()) {
      lines.append("settings \(settings.textSize) \(settings.refreshIntervalSeconds)")
    }
    return lines.joined(separator: "\n")
  }
}
