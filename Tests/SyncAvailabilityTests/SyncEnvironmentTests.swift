import Foundation
import SyncAvailability
import Testing

/// AUR-49 review B4: the fixture library's sync never reaches CloudKit or the real support directory.
struct SyncEnvironmentTests {
  private let appSupport = URL(filePath: "/Users/test/Library/Application Support", directoryHint: .isDirectory)
  private let scratch = URL(filePath: "/tmp/PulseUITestLibrary-1", directoryHint: .isDirectory)

  @Test func theLiveEnvironmentUsesApplicationSupportAndCloudKitWhenEntitled() {
    let live = SyncEnvironment.live(cloudKitEntitled: true, arguments: [], applicationSupport: appSupport)
    #expect(live.accountSource == .cloudKit)
    #expect(live.supportDirectory == appSupport.appending(path: "Sync", directoryHint: .isDirectory))
  }

  @Test func anIsolatedEnvironmentNeverUsesCloudKitOrApplicationSupport() {
    let isolated = SyncEnvironment.isolated(arguments: [], scratchDirectory: scratch)
    #expect(isolated.accountSource == .fixed(.couldNotDetermine))
    #expect(isolated.supportDirectory == scratch)
    #expect(!isolated.supportDirectory.path.hasPrefix(appSupport.path))
  }

  @Test func anIsolatedEnvironmentHonoursAForcedStatus() {
    let arguments = [CloudAccountSource.forceStatusArgument, "noAccount"]
    let isolated = SyncEnvironment.isolated(arguments: arguments, scratchDirectory: scratch)
    #expect(isolated.accountSource == .fixed(.noAccount))
  }

  /// Whatever the arguments say, an isolated environment's account is a fixed status.
  @Test(arguments: [[], ["-PulseForceCloudAccountStatus", "available"], ["-PulseUITestLibrary", "following"]])
  func anIsolatedEnvironmentIsAlwaysAFixedStatus(arguments: [String]) {
    let source = SyncEnvironment.isolated(arguments: arguments, scratchDirectory: scratch).accountSource
    #expect(source != .cloudKit)
  }
}
