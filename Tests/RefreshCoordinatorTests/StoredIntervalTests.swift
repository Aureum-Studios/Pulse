import Testing
import RefreshCoordinator

/// AUR-52: the interval is stored in the synced Settings row as whole seconds (0 = manual only).
struct StoredIntervalTests {
  @Test func everyIntervalRoundTripsThroughStoredSeconds() {
    for interval in RefreshInterval.allCases {
      #expect(RefreshInterval(storedSeconds: interval.storedSeconds) == interval)
    }
    #expect(RefreshInterval.hourly.storedSeconds == 3600)
    #expect(RefreshInterval.manualOnly.storedSeconds == 0)
  }

  @Test func zeroOrNegativeMeansManualOnly() {
    #expect(RefreshInterval(storedSeconds: 0) == .manualOnly)
    #expect(RefreshInterval(storedSeconds: -60) == .manualOnly)
  }

  @Test func anUnlistedValueFromAnotherVersionSnapsToTheNearestChoice() {
    #expect(RefreshInterval(storedSeconds: 1) == .every15Minutes)
    #expect(RefreshInterval(storedSeconds: 50 * 60) == .hourly)
    #expect(RefreshInterval(storedSeconds: 24 * 3600) == .every4Hours)
    // Equidistant: the longer interval (gentler on battery and servers).
    #expect(RefreshInterval(storedSeconds: 45 * 60) == .hourly)
  }
}
