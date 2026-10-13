import Testing
@testable import SyncAvailability

/// AUR-69: the app picks its account-status source without ever touching `CKContainer` when the
/// build lacks the CloudKit entitlement (CloudKit traps), and can be forced into a state for
/// UI checks.
struct CloudAccountSourceTests {
  @Test
  func withEntitlementUsesCloudKit() {
    #expect(CloudAccountSource.resolve(cloudKitEntitled: true, arguments: ["Pulse"]) == .cloudKit)
  }

  @Test
  func withoutEntitlementNeverUsesCloudKitAndCannotSync() {
    let source = CloudAccountSource.resolve(cloudKitEntitled: false, arguments: ["Pulse"])
    #expect(source == .fixed(.couldNotDetermine))
    #expect(!SyncAvailabilityState.evaluate(account: .couldNotDetermine, isNetworkReachable: true).canSync)
  }

  @Test(arguments: [
    ("noAccount", CloudAccountStatus.noAccount),
    ("restricted", .restricted),
    ("temporarilyUnavailable", .temporarilyUnavailable),
    ("couldNotDetermine", .couldNotDetermine),
  ])
  func launchArgumentForcesAStatus(_ raw: String, _ expected: CloudAccountStatus) {
    for entitled in [true, false] {
      let args = ["Pulse", CloudAccountSource.forceStatusArgument, raw]
      #expect(CloudAccountSource.resolve(cloudKitEntitled: entitled, arguments: args) == .fixed(expected))
    }
  }

  @Test
  func unknownOrMissingForcedValueIsIgnored() {
    let flag = CloudAccountSource.forceStatusArgument
    #expect(CloudAccountSource.resolve(cloudKitEntitled: true, arguments: ["Pulse", flag, "bogus"]) == .cloudKit)
    #expect(CloudAccountSource.resolve(cloudKitEntitled: true, arguments: ["Pulse", flag]) == .cloudKit)
  }

  @Test
  func fixedProviderReportsItsStatusAndForcedNoAccountShowsTheNotice() async {
    let status = await FixedCloudAccountStatusProvider(.noAccount).accountStatus()
    #expect(status == .noAccount)

    let controller = await SyncAvailabilityController(
      accountStatusProvider: FixedCloudAccountStatusProvider(.noAccount), engine: InertEngine())
    await controller.start()
    #expect(await controller.localOnlyNotice?.message == .neverSignedIn)
  }
}

@MainActor
private final class InertEngine: SyncRoundRunning {
  func captureLocalChanges() throws -> Int { 0 }
  func runSyncRound() async throws { Issue.record("must not sync without an account") }
  func pendingChangeCount() throws -> Int { 0 }
  func prepareForDifferentAccount() throws {}
}
