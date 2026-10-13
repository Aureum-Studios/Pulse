import Foundation
import SyncAvailability
import Testing
@testable import SyncStore

// AUR-43: SyncStore presence check behind OnboardingGate, over the shared fake cloud.
@MainActor
struct OnboardingPresenceSyncTests {
  @Test
  func newDeviceSkipsOnboardingOnceSyncBringsExistingSubscriptions() async throws {
    let world = SyncWorld()
    let first = try world.device("A")
    try first.subscribe("https://example.com/feed.xml", title: "Example")
    try await first.sync()

    let second = try world.device("B")
    #expect(try second.engine.hasSubscriptions() == false)
    #expect(await OnboardingGate.decide(using: second.engine) == .skipOnboarding)
    #expect(try second.engine.hasSubscriptions())
  }

  @Test
  func emptyCloudShowsOnboarding() async throws {
    let world = SyncWorld()
    let device = try world.device("A")
    #expect(await OnboardingGate.decide(using: device.engine) == .showOnboarding)
  }
}
