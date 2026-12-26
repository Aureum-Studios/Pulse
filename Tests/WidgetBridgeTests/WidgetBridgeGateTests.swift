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

/// AUR-56 (Osniel, Nov 2): UI-test and sample-data runs never write the real widget or snapshot.
struct WidgetSnapshotIsolationTests {
  @Test(arguments: [
    ["-PulseResetFirstRun"], ["-PulseOnboardingStub", "succeed"], ["-PulseTodayFixture"],
    ["-PulseUITestLibrary"], ["-PulseInMemoryStore"], ["-PulseSeedSavedFixture"], ["/path/Pulse", "-PulseAnythingNew"],
  ])
  func anyPulseLaunchSwitchIsolates(arguments: [String]) {
    #expect(WidgetSnapshotIsolation.isIsolated(arguments: arguments, environment: [:]))
  }

  @Test func xcTestHostedAndPreviewRunsAreIsolated() {
    #expect(WidgetSnapshotIsolation.isIsolated(arguments: [], environment: ["XCTestConfigurationFilePath": "/x.xctestconfiguration"]))
    #expect(WidgetSnapshotIsolation.isIsolated(arguments: [], environment: ["XCODE_RUNNING_FOR_PREVIEWS": "1"]))
  }

  @Test func aNormalLaunchIsNotIsolated() {
    #expect(!WidgetSnapshotIsolation.isIsolated(arguments: ["/Applications/Pulse.app/Contents/MacOS/Pulse"], environment: ["HOME": "/Users/x"]))
    #expect(!WidgetSnapshotIsolation.isIsolated(arguments: ["Pulse", "-NSDocumentRevisionsDebugMode", "YES"], environment: [:]))
    #expect(!WidgetSnapshotIsolation.isIsolated(arguments: ["Pulse"], environment: ["XCODE_RUNNING_FOR_PREVIEWS": "0"]))
  }

  @Test(arguments: ["/tmp/foo-Pulse/bar", "/Users/me/-Pulse/Pulse", "foo-PulseResetFirstRun"])
  func aMidStringPulseArgumentIsNotIsolated(argument: String) {
    #expect(!WidgetSnapshotIsolation.isIsolated(arguments: [argument], environment: [:]))
  }

  @Test func anIsolatedEntitledLaunchNeverProbesTheContainer() {
    var probed = false
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: true, isolated: true) { probed = true; return true } == .isolated)
    #expect(!probed)
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: false, isolated: true, containerReachable: true) == .off)
    #expect(WidgetBridgeGate.resolve(appGroupEntitled: true, isolated: false, containerReachable: true) == .bridge)
  }
}
