import Foundation

/// Where one launch's sync keeps its device-local state (device ID, `availability.json`) and how it
/// learns the iCloud account. The app picks it once, at launch, and passes it to everything sync
/// builds (AUR-49 review B4).
///
/// `isolated` is for the Debug UI-test fixture library: the account is a fixed status (never
/// CloudKit, whatever the build, so never `.available` and no round ever runs) and the state lives
/// in a scratch directory, so a fixture run never touches the real iCloud account, the real device
/// ID or `Application Support/Sync`.
public struct SyncEnvironment: Sendable, Equatable {
  public let accountSource: CloudAccountSource
  public let supportDirectory: URL

  public init(accountSource: CloudAccountSource, supportDirectory: URL) {
    self.accountSource = accountSource
    self.supportDirectory = supportDirectory
  }

  /// The app's own: `<applicationSupport>/Sync`, and the account CloudKit reports when the build
  /// is entitled (a debug-forced status still wins, `CloudAccountSource.resolve`).
  public static func live(cloudKitEntitled: Bool, arguments: [String], applicationSupport: URL) -> SyncEnvironment {
    SyncEnvironment(
      accountSource: CloudAccountSource.resolve(cloudKitEntitled: cloudKitEntitled, arguments: arguments),
      supportDirectory: applicationSupport.appending(path: "Sync", directoryHint: .isDirectory))
  }

  /// Fixture runs: a fixed status (`-PulseForceCloudAccountStatus` if given, else
  /// `.couldNotDetermine`, what a build without CloudKit reports) and `scratchDirectory` for state.
  /// The caller passes a fresh directory per launch.
  public static func isolated(arguments: [String], scratchDirectory: URL) -> SyncEnvironment {
    SyncEnvironment(
      accountSource: CloudAccountSource.resolve(cloudKitEntitled: false, arguments: arguments),
      supportDirectory: scratchDirectory)
  }
}
