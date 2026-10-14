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

/// AUR-69 r1 (B3): `Message` raw values are a persisted contract, and an unknown one must never
/// cost the rest of the snapshot (losing `lastKnownAccountID` would skip a needed rebaseline).
struct SnapshotDismissalDecodingTests {
  @Test
  func unknownDismissedMessageDecodesAsNilAndKeepsAccountState() throws {
    let json = #"{"lastKnownAccountID":"A","hasEverHadAccount":true,"dismissedLocalOnlyMessage":"renamedInTheFuture"}"#
    let snapshot = try JSONDecoder().decode(SyncAvailabilitySnapshot.self, from: Data(json.utf8))
    #expect(snapshot.lastKnownAccountID == "A")
    #expect(snapshot.hasEverHadAccount)
    #expect(snapshot.dismissedLocalOnlyMessage == nil)
  }

  @Test
  func unknownDismissedMessageInFileKeepsAccountAcrossLoad() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("aur69-\(UUID().uuidString)/availability.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(#"{"lastKnownAccountID":"A","hasEverHadAccount":true,"dismissedLocalOnlyMessage":42}"#.utf8).write(to: url)
    let loaded = try #require(JSONFileSyncAvailabilityPersistence(fileURL: url).load())
    #expect(loaded.lastKnownAccountID == "A")
    #expect(loaded.dismissedLocalOnlyMessage == nil)
  }

  /// Renaming a case changes what's on disk; update this list only with a migration.
  @Test
  func persistedMessageRawValuesArePinned() {
    let pinned: [SyncStatusSummary.Message: String] = [
      .checking: "checking", .upToDate: "upToDate", .syncing: "syncing", .offline: "offline",
      .signedOut: "signedOut", .neverSignedIn: "neverSignedIn", .restricted: "restricted",
      .temporarilyUnavailable: "temporarilyUnavailable", .couldNotDetermine: "couldNotDetermine",
      .localStoreUnavailable: "localStoreUnavailable", .deviceIdentityUnavailable: "deviceIdentityUnavailable",
    ]
    #expect(Set(pinned.keys) == Set(SyncStatusSummary.Message.allCases))
    for (message, raw) in pinned {
      #expect(message.rawValue == raw)
    }
  }
}
