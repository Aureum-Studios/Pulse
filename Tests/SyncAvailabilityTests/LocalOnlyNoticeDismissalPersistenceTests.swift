import Foundation
import Testing
@testable import SyncAvailability

/// AUR-69: dismissing the local-only notice survives relaunch, but only for the same reason,
/// and signing in to iCloud clears it durably.
@MainActor
struct LocalOnlyNoticeDismissalPersistenceTests {
  @Test
  func dismissalSurvivesRelaunchForTheSameReason() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .noAccount, clock: TestClock())
    await device.controller.start()
    device.controller.dismissLocalOnlyNotice()

    await device.relaunch()

    #expect(device.controller.dismissedLocalOnlyMessage == .neverSignedIn)
    #expect(device.controller.localOnlyNotice == nil)
  }

  @Test
  func persistedDismissalDoesNotHideADifferentReasonAfterRelaunch() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .noAccount, clock: TestClock())
    await device.controller.start()
    device.controller.dismissLocalOnlyNotice()

    await device.account.set(.restricted)
    await device.relaunch()

    #expect(device.controller.localOnlyNotice?.message == .restricted)
  }

  @Test
  func signInClearsPersistedDismissal() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .available(accountID: "A"), clock: TestClock())
    await device.controller.start()
    await device.setAccount(.noAccount)
    device.controller.dismissLocalOnlyNotice()
    await device.setAccount(.available(accountID: "A"))
    await device.setAccount(.noAccount)

    await device.relaunch()

    #expect(device.controller.localOnlyNotice?.message == .signedOut)
  }

  @Test
  func jsonFileRoundTripsDismissalAndReadsOlderSnapshots() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("aur69-\(UUID().uuidString)/availability.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = JSONFileSyncAvailabilityPersistence(fileURL: url)
    store.save(SyncAvailabilitySnapshot(hasEverHadAccount: true, dismissedLocalOnlyMessage: .signedOut))
    #expect(store.load()?.dismissedLocalOnlyMessage == .signedOut)

    // Snapshot written before AUR-69 has no dismissal key.
    try Data(#"{"hasEverHadAccount":true,"lastKnownAccountID":"A"}"#.utf8).write(to: url)
    let old = try #require(store.load())
    #expect(old.lastKnownAccountID == "A")
    #expect(old.dismissedLocalOnlyMessage == nil)
  }
}
