import Testing
import SyncAvailability
@testable import SettingsPresentation

/// Settings → iCloud: a non-blocking status line from the sync controller's summary.
struct ICloudStatusRowTests {
  @Test func showsTheSummaryMessageText() {
    for message in SyncStatusSummary.Message.allCases {
      let row = ICloudStatusRow(message: message, severity: .normal, pendingChangeCount: 0)
      #expect(row.text == message.defaultText)
    }
  }

  @Test func symbolFollowsSeverity() {
    #expect(ICloudStatusRow(message: .upToDate, severity: .normal, pendingChangeCount: 0).systemImage == "checkmark.icloud")
    #expect(ICloudStatusRow(message: .offline, severity: .info, pendingChangeCount: 0).systemImage == "icloud.slash")
    #expect(ICloudStatusRow(message: .restricted, severity: .warning, pendingChangeCount: 0).systemImage == "exclamationmark.icloud")
  }

  @Test func checkingAndSyncingShowActivity() {
    #expect(ICloudStatusRow(message: .syncing, severity: .normal, pendingChangeCount: 0).systemImage == "arrow.triangle.2.circlepath.icloud")
  }

  @Test func pendingChangesAreCountedOnlyWhenThereAreSome() {
    #expect(ICloudStatusRow(message: .offline, severity: .info, pendingChangeCount: 0).pendingText == nil)
    #expect(ICloudStatusRow(message: .offline, severity: .info, pendingChangeCount: 1).pendingText == "1 change waiting to sync")
    #expect(ICloudStatusRow(message: .offline, severity: .info, pendingChangeCount: 3).pendingText == "3 changes waiting to sync")
  }
}
