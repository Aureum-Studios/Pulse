import Foundation
import SyncAvailability
import Testing
@testable import SyncStore

// AUR-43: OnboardingGate over the real SyncEngine + LibraryQueries presence check, on the fake cloud.
@MainActor
struct OnboardingPresenceSyncTests {
  private func decide(_ device: SimulatedDevice) async -> OnboardingDecision {
    await OnboardingGate.decide(rounds: device.engine, presence: LibrarySubscriptionPresence(context: device.context))
  }

  @Test
  func newDeviceSkipsOnboardingOnceSyncBringsExistingSubscriptions() async throws {
    let world = SyncWorld()
    let first = try world.device("A")
    try first.subscribe("https://example.com/feed.xml", title: "Example")
    try await first.sync()

    let second = try world.device("B")
    #expect(try LibraryQueries.hasSubscriptions(in: second.context) == false)
    #expect(await decide(second) == .skipOnboarding)
    #expect(try LibraryQueries.hasSubscriptions(in: second.context))
  }

  @Test
  func emptyCloudShowsOnboarding() async throws {
    let world = SyncWorld()
    let device = try world.device("A")
    #expect(await decide(device) == .showOnboarding)
  }

  @Test
  func offlineOrFailedFetchShowsOnboarding() async throws {
    let world = SyncWorld()
    let first = try world.device("A")
    try first.subscribe("https://example.com/feed.xml")
    try await first.sync()

    let offline = try world.device("B")
    try await world.link("B").setOnline(false)
    #expect(await decide(offline) == .showOnboarding)

    let failing = try world.device("C")
    try await world.link("C").failNextFetch()
    #expect(await decide(failing) == .showOnboarding)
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
    #expect(await decide(second) == .showOnboarding)
    #expect(try LibraryQueries.hasSubscriptions(in: second.context) == false)
  }

  @Test
  func roundAlreadyInFlight_isJoined_andExistingUserSkipsOnboarding() async throws {
    let world = SyncWorld()
    let first = try world.device("A")
    try first.subscribe("https://example.com/feed.xml")
    try await first.sync()

    let second = try world.device("B")
    let launchRound = Task { try await second.sync() }
    for _ in 0..<100 where !second.engine.isSyncRoundInFlight { await Task.yield() }
    try #require(second.engine.isSyncRoundInFlight)
    // A direct second sync() still refuses to overlap; the gate joins the running round instead.
    await #expect(throws: SyncEngineError.syncAlreadyInProgress) { try await second.sync() }
    #expect(await decide(second) == .skipOnboarding)
    let report = try await launchRound.value
    #expect(report.applied > 0)
    #expect(second.engine.isSyncRoundInFlight == false)
  }
}
