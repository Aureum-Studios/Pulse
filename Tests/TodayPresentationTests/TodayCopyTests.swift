import Foundation
import Testing
import TodayComposer
@testable import TodayPresentation

/// Today copy (AUR-48): recovery is pull-to-refresh or Try Again, never a relaunch (AUR-76 rule).
struct TodayCopyTests {
  private static var everyString: [String] {
    let empties = [TodayEmptyState.noFeeds, .noItems, .allCaughtUp].map(TodayEmptyContent.init)
      .flatMap { [$0.title, $0.message, $0.refreshHint] }
    let buckets = TodayTimeBucket.allCases.map { TodayCopy.sectionTitle(.time($0)) }
    return empties + buckets + [
      TodayCopy.loadingTitle, TodayCopy.refreshHint, TodayCopy.addFeeds, TodayCopy.failedTitle,
      TodayCopy.failedMessage, TodayCopy.tryAgain, TodayCopy.refresh, TodayCopy.newStories(2),
      TodayCopy.moreInSection(4), TodayCopy.untitled, TodayCopy.sectionTitle(.unfiled),
      TodayCopy.readState(isUnread: true), TodayCopy.readState(isUnread: false),
      TodayCopy.refreshFailedMessage, TodayCopy.refreshPartlyFailedMessage(failed: 2),
    ]
  }

  @Test func noCopyAsksTheUserToRelaunch() {
    for text in Self.everyString {
      let lower = text.lowercased()
      for word in ["relaunch", "restart", "quit", "reopen", "close the app"] {
        #expect(!lower.contains(word), "\(text)")
      }
    }
  }

  @Test func refreshHintNamesTheGestureForThePlatform() {
    #if os(macOS)
    #expect(TodayCopy.refreshHint.contains("⌘R"))
    #else
    #expect(TodayCopy.refreshHint.lowercased().contains("pull down"))
    #endif
  }

  /// VoiceOver hears read vs unread (the dot and the dimming are visual only).
  @Test func cardsSayWhetherTheyAreRead() {
    #expect(TodayCopy.readState(isUnread: true) == "Unread")
    #expect(TodayCopy.readState(isUnread: false) == "Read")
  }

  @Test func sectionTitlesNameTheirBucketAndFolder() {
    #expect(TodayCopy.sectionTitle(.time(.lastHour)) == "Last Hour")
    #expect(TodayCopy.sectionTitle(.folder(id: "f", name: "Tech")) == "Tech")
    #expect(TodayCopy.sectionTitle(.timeAndFolder(.yesterday, .folder(id: "f", name: "Tech"))) == "Yesterday · Tech")
  }
}

/// The adaptive grid (AUR-48): one column on phones and narrow windows, more as the window widens.
struct TodayGridMetricsTests {
  @Test(arguments: [(320.0, 1), (599, 1), (600, 2), (999, 2), (1000, 3), (1600, 3)])
  func columnsFollowTheWidth(width: Double, columns: Int) {
    #expect(TodayGridMetrics.columns(forWidth: width) == columns)
  }
}
