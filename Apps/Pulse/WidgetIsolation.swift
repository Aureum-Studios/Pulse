import Foundation
import WidgetBridge

extension RefreshEnvironment {
  /// AUR-56 (Osniel, Nov 2): UI-test, preview and sample-data launches never write the real
  /// app-group snapshot or reload the real widget (`WidgetSnapshotIsolation`, tested in the
  /// package). Launch arguments count only in Debug, the only builds with `-Pulse…` switches.
  nonisolated static var widgetIsolated: Bool {
    var arguments: [String] = []
    #if DEBUG
      arguments = ProcessInfo.processInfo.arguments
    #endif
    return WidgetSnapshotIsolation.isIsolated(
      arguments: arguments, environment: ProcessInfo.processInfo.environment)
  }
}
