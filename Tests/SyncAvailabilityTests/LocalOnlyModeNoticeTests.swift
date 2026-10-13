import Foundation
import Testing
@testable import SyncAvailability

struct LocalOnlyModeNoticeTests {
  @Test
  func noticeSubsetIsExactlyTheLocalOnlyMessages() {
    let produced = Set(SyncStatusSummary.Message.allCases.filter { LocalOnlyModeNotice(message: $0) != nil })
    #expect(produced == [.neverSignedIn, .signedOut, .restricted, .localStoreUnavailable, .deviceIdentityUnavailable])
    #expect(produced == LocalOnlyModeNotice.messages)
  }

  @Test(arguments: SyncStatusSummary.Message.allCases)
  func noticeTextIsTheStatusRowText(_ message: SyncStatusSummary.Message) {
    guard let notice = LocalOnlyModeNotice(message: message) else { return }
    #expect(notice.text == message.defaultText)
    #expect(!notice.isBlocking)
  }

  @Test
  func eachReasonExplainsLocalUseAndSync() {
    let off = LocalOnlyModeNotice(message: .neverSignedIn)!.text
    #expect(off.contains("Pulse works fully on this device"))
    #expect(off.contains("Sign in to iCloud"))
    #expect(off.contains("sync is off"))

    let signedOut = LocalOnlyModeNotice(message: .signedOut)!.text
    #expect(signedOut.contains("stays on this device"))
    #expect(signedOut.contains("sign back in"))

    let restricted = LocalOnlyModeNotice(message: .restricted)!.text
    #expect(restricted.contains("restricted"))
    #expect(restricted.contains("keeps working locally"))
  }

  @Test
  func statesMapThroughTheSummary() {
    func notice(_ s: SyncAvailabilityState, _ had: Bool) -> SyncStatusSummary.Message? {
      LocalOnlyModeNotice(summary: SyncStatusSummary(state: s, pendingChangeCount: 0, lastSuccessfulSync: nil, hasEverHadAccount: had))?.message
    }
    #expect(notice(.signedOut, false) == .neverSignedIn)
    #expect(notice(.signedOut, true) == .signedOut)
    #expect(notice(.iCloudUnavailable(.restricted), false) == .restricted)
    for s in [SyncAvailabilityState.unknown, .available, .resuming, .offline,
              .iCloudUnavailable(.temporarilyUnavailable), .iCloudUnavailable(.couldNotDetermine)] {
      #expect(notice(s, true) == nil)
      #expect(notice(s, false) == nil)
    }
  }
}

@MainActor
struct LocalOnlyModeControllerTests {
  @Test
  func withoutICloudTheAppWorksLocallyAndExplainsSyncIsUnavailable() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .noAccount, clock: TestClock())
    await device.controller.start()

    #expect(device.controller.localOnlyNotice?.message == .neverSignedIn)
    #expect(!device.controller.status.isBlocking)

    await device.write("Feed", "f1", "One")
    #expect(device.payload("Feed", "f1") == "One")
    #expect(device.controller.localOnlyNotice != nil)

    await device.setAccount(.available(accountID: "A"))
    #expect(device.controller.localOnlyNotice == nil)
  }

  @Test
  func signingOutLaterExplainsPausedSync() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .available(accountID: "A"), clock: TestClock())
    await device.controller.start()
    #expect(device.controller.localOnlyNotice == nil)
    await device.setAccount(.noAccount)
    #expect(device.controller.localOnlyNotice?.message == .signedOut)
  }

  @Test
  func dismissHidesNoticeForTheCurrentReason() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .noAccount, clock: TestClock())
    await device.controller.start()
    device.controller.dismissLocalOnlyNotice()
    #expect(device.controller.localOnlyNotice == nil)
    #expect(device.controller.dismissedLocalOnlyMessage == .neverSignedIn)
    // Same reason on a later status check stays hidden.
    await device.controller.refreshAccountStatus()
    #expect(device.controller.localOnlyNotice == nil)
  }

  @Test
  func noticeReappearsWhenTheReasonChanges() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .noAccount, clock: TestClock())
    await device.controller.start()
    device.controller.dismissLocalOnlyNotice()
    await device.setAccount(.restricted)
    #expect(device.controller.localOnlyNotice?.message == .restricted)
  }

  @Test
  func signInResetsDismissal() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .available(accountID: "A"), clock: TestClock())
    await device.controller.start()
    await device.setAccount(.noAccount)
    device.controller.dismissLocalOnlyNotice()
    #expect(device.controller.localOnlyNotice == nil)

    await device.setAccount(.available(accountID: "A"))
    #expect(device.controller.dismissedLocalOnlyMessage == nil)
    await device.setAccount(.noAccount)
    #expect(device.controller.localOnlyNotice?.message == .signedOut)
  }

  @Test
  func dismissWithNoNoticeIsANoOp() async {
    let device = FakeDevice(cloud: FakeCloud(), account: .available(accountID: "A"), clock: TestClock())
    await device.controller.start()
    device.controller.dismissLocalOnlyNotice()
    #expect(device.controller.dismissedLocalOnlyMessage == nil)
  }
}
