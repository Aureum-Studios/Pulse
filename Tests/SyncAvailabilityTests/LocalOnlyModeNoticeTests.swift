import Foundation
import Testing
@testable import SyncAvailability

struct LocalOnlyModeNoticeTests {
  @Test
  func persistentICloudConditionsProduceANotice() {
    typealias N = LocalOnlyModeNotice
    #expect(N.notice(for: .signedOut, hasEverHadAccount: false)?.reason == .iCloudOff)
    #expect(N.notice(for: .signedOut, hasEverHadAccount: true)?.reason == .signedOut)
    #expect(N.notice(for: .iCloudUnavailable(.restricted), hasEverHadAccount: false)?.reason == .restricted)
  }

  @Test(arguments: [
    SyncAvailabilityState.unknown, .available, .resuming, .offline,
    .iCloudUnavailable(.temporarilyUnavailable), .iCloudUnavailable(.couldNotDetermine),
  ])
  func usableOrTransientStatesShowNoNotice(_ state: SyncAvailabilityState) {
    #expect(LocalOnlyModeNotice.notice(for: state, hasEverHadAccount: true) == nil)
    #expect(LocalOnlyModeNotice.notice(for: state, hasEverHadAccount: false) == nil)
  }

  @Test(arguments: LocalOnlyModeNotice.Reason.allCases)
  func noticeIsNonBlockingAndExplainsLocalUse(_ reason: LocalOnlyModeNotice.Reason) {
    let notice = LocalOnlyModeNotice(reason: reason)
    #expect(!notice.isBlocking)
    #expect(notice.isDismissible)
    #expect(!notice.title.isEmpty)
    #expect(notice.body.contains("this device"))
    #expect(notice.body.lowercased().contains("sync"))
  }
}

@MainActor
struct LocalOnlyModeControllerTests {
  @Test
  func withoutICloudTheAppWorksLocallyAndExplainsSyncIsUnavailable() async {
    let cloud = FakeCloud()
    let device = FakeDevice(cloud: cloud, account: .noAccount, clock: TestClock())
    await device.controller.start()

    #expect(device.controller.localOnlyNotice == LocalOnlyModeNotice(reason: .iCloudOff))
    #expect(device.controller.status.message == .neverSignedIn)
    #expect(!device.controller.status.isBlocking)

    // Local edits still succeed and read back.
    await device.write("Feed", "f1", "One")
    #expect(device.payload("Feed", "f1") == "One")
    #expect(device.controller.localOnlyNotice != nil)

    // Signing in clears the notice.
    await device.setAccount(.available(accountID: "A"))
    #expect(device.controller.localOnlyNotice == nil)
  }

  @Test
  func signingOutLaterExplainsPausedSync() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .available(accountID: "A"), clock: TestClock())
    await device.controller.start()
    #expect(device.controller.localOnlyNotice == nil)
    await device.setAccount(.noAccount)
    #expect(device.controller.localOnlyNotice?.reason == .signedOut)
  }
}
