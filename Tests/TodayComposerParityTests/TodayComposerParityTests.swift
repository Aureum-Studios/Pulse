#if canImport(SwiftData)
import Foundation
@testable import SyncStore
import Testing
@testable import TodayComposer

// Drift guards: TodayComposer mirrors SyncStore types it can't import (it must build on Linux).
// Apple platforms only, like OPMLServiceParityTests.
struct TodayComposerParityTests {
  @Test
  func sectioningRawValuesMatchTodaySectioningMode() {
    #expect(Set(TodaySectioning.allCases.map(\.rawValue)) == Set(TodaySectioningMode.allCases.map(\.rawValue)))
  }

  @Test(arguments: ["Tech News", "tech news", "  Tech   News ", "Tech\u{00A0}News\u{200B}", "\u{FEFF}TECH\nnews", "Café", "Other"])
  func folderNameKeyMatchesSyncStore(_ name: String) {
    #expect(TodayFolderNameKey.key(name) == FolderNameKey.key(name))
  }

  @Test
  func effectiveDateMatchesReadStateCoverageDate() {
    let seen = Date(timeIntervalSince1970: 1_000_000)
    let cases: [(Date?, Date?)] = [(nil, nil), (seen - 50, nil), (nil, seen - 70), (seen - 10, seen - 90), (nil, seen + 99)]
    for (published, updated) in cases {
      let item = Item(id: "i", published: published, updatedAt: updated, firstSeenAt: seen)
      let today = TodayItem(id: "i", feedID: "f", published: published, updatedAt: updated, firstSeenAt: seen)
      #expect(today.effectiveDate == ReadState.coverageDate(for: item))
    }
  }
}
#endif
