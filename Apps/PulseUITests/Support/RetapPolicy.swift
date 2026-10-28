import Darwin
import Foundation

/// Whether a dropped-tap retry (`UIDriver.tapRetryingIfDropped`, `UIDriver.select`) may pass.
/// A retap is a workaround for a loaded machine; on an idle one it hides a control that ignored
/// its first tap, so there it fails the test.
///
/// Set `PULSE_UITEST_RETAPS` in the test runner's environment (`xcodebuild` passes
/// `TEST_RUNNER_PULSE_UITEST_RETAPS=…` through, minus the prefix):
/// - `strict`: every retap fails.
/// - `allow`: retaps pass (still logged).
/// - unset (default): read at each retap; it passes only while the host's 1-minute load average
///   is at least its active core count (the simulator shares the host kernel, so both are the
///   Mac's). Load that can't be read counts as idle.
struct RetapPolicy: CustomStringConvertible {
  static let environmentKey = "PULSE_UITEST_RETAPS"

  let allowsRetaps: Bool
  let description: String

  static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> RetapPolicy {
    switch environment[environmentKey] {
    case "strict": return RetapPolicy(allowsRetaps: false, description: "\(environmentKey)=strict")
    case "allow": return RetapPolicy(allowsRetaps: true, description: "\(environmentKey)=allow")
    default: break
    }
    let cores = ProcessInfo.processInfo.activeProcessorCount
    var load = [Double](repeating: 0, count: 1)
    guard getloadavg(&load, 1) == 1 else {
      return RetapPolicy(allowsRetaps: false, description: "auto: load unreadable, retaps disallowed")
    }
    let loaded = load[0] >= Double(cores)
    return RetapPolicy(
      allowsRetaps: loaded,
      description: String(format: "auto: load %.1f, %d cores, retaps %@", load[0], cores, loaded ? "allowed" : "disallowed"))
  }
}
