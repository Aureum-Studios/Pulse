import Foundation
import SyncAvailability
import Testing
@testable import SyncStore

/// iCloud signed in as Apple ID "A" (the network itself is simulated by each device's `DeviceLink`).
private struct SignedInAccount: CloudAccountStatusProviding {
  func accountStatus() async -> CloudAccountStatus { .available(accountID: "A") }
}

// AUR-43: OnboardingGate through SyncAvailabilityController over the real SyncEngine and the
// LibraryQueries presence check, on the shared fake cloud.
@MainActor
struct OnboardingPresenceSyncTests {
  private func controller(for device: SimulatedDevice) -> SyncAvailabilityController {
    SyncAvailabilityController(accountStatusProvider: SignedInAccount(), engine: device.engine)
  }

  private func decide(_ device: SimulatedDevice, _ controller: SyncAvailabilityController) async -> OnboardingDecision {
    await OnboardingGate.decide(rounds: controller, presence: LibrarySubscriptionPresence(context: device.context))
  }

  private func worldWithExistingFeed() async throws -> SyncWorld {
    let world = SyncWorld()
    let first = try world.device("A")
    try first.subscribe("https://example.com/feed.xml", title: "Example")
    try await first.sync()
    return world
  }

  @Test
  func newDeviceSkipsOnboardingOnceSyncBringsExistingSubscriptions() async throws {
    let world = try await worldWithExistingFeed()
    let second = try world.device("B")
    #expect(try LibraryQueries.hasSubscriptions(in: second.context) == false)
    #expect(await decide(second, controller(for: second)) == .skipOnboarding)
    #expect(try LibraryQueries.hasSubscriptions(in: second.context))
  }

  @Test
  func emptyCloudShowsOnboarding() async throws {
    let world = SyncWorld()
    let device = try world.device("A")
    #expect(await decide(device, controller(for: device)) == .showOnboarding)
  }

  @Test
  func offlineOrFailedFetchShowsOnboarding() async throws {
    let world = try await worldWithExistingFeed()

    let offline = try world.device("B")
    try await world.link("B").setOnline(false)
    #expect(await decide(offline, controller(for: offline)) == .showOnboarding)

    let failing = try world.device("C")
    try await world.link("C").failNextFetch()
    #expect(await decide(failing, controller(for: failing)) == .showOnboarding)
  }

  @Test
  func cloudWhoseOnlyFeedWasUnsubscribedShowsOnboarding() async throws {
    let world = SyncWorld()
    let first = try world.device("A")
    let feed = try first.subscribe("https://example.com/feed.xml")
    try await first.sync()
    world.clock.advance()
    try FeedUnsubscription.unsubscribe(feed, in: first.context)
    try await first.sync()

    let second = try world.device("B")
    #expect(await decide(second, controller(for: second)) == .showOnboarding)
    #expect(try LibraryQueries.hasSubscriptions(in: second.context) == false)
  }

  @Test
  func launchPassAlreadyRunning_isJoined_andExistingUserSkipsOnboarding() async throws {
    let world = try await worldWithExistingFeed()
    let second = try world.device("B")
    let controller = controller(for: second)
    let launch = Task { await controller.start() }
    for _ in 0..<1000 where controller.state != .resuming { await Task.yield() }
    try #require(controller.state == .resuming)

    #expect(await decide(second, controller) == .skipOnboarding)
    await launch.value
    #expect(controller.lastFailure == nil)
    #expect(controller.lastSuccessfulSync != nil)
  }

  /// Reviewer probe P5 (r2) on the real engine: the gate's pass is running when the launch
  /// `start()`, `syncNow()` and an edit arrive. No `syncAlreadyInProgress` failure, and the extra
  /// pass still pushes the edit.
  @Test
  func p5_launchAndEditDuringGatePass_areNotFailures_andNoPassIsDropped() async throws {
    let world = try await worldWithExistingFeed()
    let second = try world.device("B")
    let controller = controller(for: second)
    let gate = Task { await decide(second, controller) }
    for _ in 0..<1000 where controller.state != .resuming { await Task.yield() }
    try #require(controller.state == .resuming)

    await controller.start()
    await controller.syncNow()
    try second.subscribe("https://example.com/second.xml")
    await controller.localChangesDidOccur()
    #expect(controller.lastFailure == nil)

    #expect(await gate.value == .skipOnboarding)
    #expect(controller.lastFailure == nil)
    #expect(controller.lastSuccessfulSync != nil)
    #expect(controller.pendingChangeCount == 0)
    let cloudFeeds = try await world.cloudRecords(.feed).map(\.key.id)
    #expect(cloudFeeds.contains("https://example.com/second.xml"))
  }
}
