import Testing
import WidgetBridge

// r2 B2: the PULSE_APP_GROUP gate's policy is pure and tested here; the app only maps the outcome
// (off: NoWidgetBridge; bridge: the bridge; misconfigured: log, assertionFailure, NoWidgetBridge).
struct WidgetBridgeGateTests {
  @Test(arguments: [
    (false, false, WidgetBridgeGate.off),
    (false, true, WidgetBridgeGate.off),  // macOS hands out a container without the entitlement
    (true, true, WidgetBridgeGate.bridge),
    (true, false, WidgetBridgeGate.misconfigured),
  ])
  func resolve(entitled: Bool, reachable: Bool, expected: WidgetBridgeGate) {
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: entitled, containerReachable: reachable) == expected)
  }

  /// Off never asks for the container, so an unentitled build never touches the app group.
  @Test func offNeverProbesTheContainer() {
    var probed = false
    let gate = WidgetBridgeGate.resolve(appGroupEntitled: false) { probed = true; return true }
    #expect(gate == .off && !probed)
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: true) { true } == .bridge)
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: true) { false } == .misconfigured)
  }
}
