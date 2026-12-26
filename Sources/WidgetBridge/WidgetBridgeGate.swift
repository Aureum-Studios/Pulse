/// Whether the app hands refreshes and library changes to the widget bridge (AUR-55, r2 B2). The
/// policy behind the app's `PULSE_APP_GROUP` build flag, kept pure so it is tested; the app only
/// maps the outcome.
///
/// The app-group entitlement itself is AUR-56's (PQ1): until a build is entitled, the bridge is
/// off. The group ID is the same on iOS and macOS (``PulseAppGroup/identifier``, PQ3).
public enum WidgetBridgeGate: Equatable, Sendable {
  /// Not entitled: no bridge, and the container is never asked for. (macOS would hand out a
  /// container without the entitlement, so "reachable" alone must never turn the bridge on.)
  case off
  /// Entitled and the container is reachable: write snapshots and reload widgets.
  case bridge
  /// Entitled but the container can't be reached: a provisioning bug. The app asserts in debug
  /// builds and runs without widgets.
  case misconfigured
  /// A UI-test, test-hosted, preview or sample-data run (``WidgetSnapshotIsolation``, AUR-56): no
  /// bridge, and the container is never asked for, so the real widget and snapshot stay untouched.
  case isolated

  public static func resolve(
    appGroupEntitled: Bool, isolated: Bool = false, containerReachable: Bool
  ) -> WidgetBridgeGate {
    resolve(appGroupEntitled: appGroupEntitled, isolated: isolated) { containerReachable }
  }

  /// As above, asking for the container only when entitled and not isolated.
  public static func resolve(
    appGroupEntitled: Bool, isolated: Bool = false, containerReachable: () -> Bool
  ) -> WidgetBridgeGate {
    guard appGroupEntitled else { return .off }
    guard !isolated else { return .isolated }
    return containerReachable() ? .bridge : .misconfigured
  }
}
