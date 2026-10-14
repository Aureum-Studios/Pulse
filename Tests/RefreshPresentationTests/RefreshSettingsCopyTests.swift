import Foundation
import RefreshCoordinator
import Testing
@testable import RefreshPresentation

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let enUS = Locale(identifier: "en_US")

struct RefreshSettingsCopyTests {
  @Test func explanationSaysBackgroundRefreshIsBestEffortOSControlledAndMaySkip() {
    let text = RefreshSettingsCopy.backgroundExplanation
    #expect(text.contains("best effort"))
    #expect(text.contains("the system decides"))
    #expect(text.contains("may skip it entirely"))
  }

  @Test func explanationPromisesOnlyARefreshAtLaunchNotOnEveryOpen() {
    let text = RefreshSettingsCopy.backgroundExplanation
    #expect(text.contains("when Pulse launches"))
    #expect(!text.contains("when you open"))
    #expect(text.contains("pull to refresh"))
  }

  @Test func everyIntervalHasADistinctTitle() {
    let titles = RefreshInterval.allCases.map(RefreshSettingsCopy.title(for:))
    #expect(Set(titles).count == RefreshInterval.allCases.count)
    #expect(RefreshSettingsCopy.title(for: .manualOnly) == "Manually only")
    #expect(RefreshSettingsCopy.title(for: .every15Minutes) == "About every 15 minutes")
  }

  @Test func lastRefreshedNever() {
    #expect(RefreshSettingsCopy.lastRefreshed(nil, now: t0, locale: enUS) == "Never")
  }

  private static let relativeCases: [(TimeInterval, String)] = [
    (0, "Just now"),
    (59, "Just now"),
    (60, "1 minute ago"),
    (5 * 60, "5 minutes ago"),
    (3600, "1 hour ago"),
    (2 * 3600, "2 hours ago"),
    (86_400, "1 day ago"),
    (4 * 86_400, "4 days ago"),
  ]

  @Test(arguments: relativeCases)
  func lastRefreshedRelative(ago: TimeInterval, expected: String) {
    #expect(RefreshSettingsCopy.lastRefreshed(t0.addingTimeInterval(-ago), now: t0, locale: enUS) == expected)
  }

  /// A stored time ahead of this device's clock never reads as "in 2 hours".
  @Test(arguments: [30.0, 2 * 3600.0, 3 * 86_400.0])
  func futureTimesClampToJustNow(ahead: TimeInterval) {
    #expect(RefreshSettingsCopy.lastRefreshed(t0.addingTimeInterval(ahead), now: t0, locale: enUS) == "Just now")
  }

  @Test func relativeTimeFollowsTheInjectedLocale() {
    let es = RefreshSettingsCopy.lastRefreshed(
      t0.addingTimeInterval(-300), now: t0, locale: Locale(identifier: "es_ES"))
    #expect(es != "5 minutes ago")
    #expect(es.contains("5"))
  }
}
