/// Whether this launch must leave the real widget alone (AUR-56, Osniel Nov 2): UI-test,
/// test-hosted, preview and sample-data runs never write the app-group snapshot or thumbnails and
/// never reload the real widget's timelines, so a test library can't show up on the home screen.
///
/// Isolated when any of these hold:
/// - a launch argument starts with `-Pulse` (every Debug test/fixture switch: `-PulseResetFirstRun`,
///   `-PulseOnboardingStub`, `-PulseTodayFixture`, `-PulseUITestLibrary`, `-PulseInMemoryStore`…);
///   the app passes its arguments only in Debug builds, where those switches exist;
/// - the process is hosted by XCTest (`XCTestConfigurationFilePath`);
/// - it is an Xcode preview (`XCODE_RUNNING_FOR_PREVIEWS=1`).
///
/// Checked before the app group is asked for, so an isolated run never even opens the container.
public enum WidgetSnapshotIsolation {
  public static let launchArgumentPrefix = "-Pulse"

  public static func isIsolated(arguments: [String], environment: [String: String]) -> Bool {
    arguments.contains { $0.hasPrefix(launchArgumentPrefix) }
      || environment["XCTestConfigurationFilePath"] != nil
      || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
  }
}
