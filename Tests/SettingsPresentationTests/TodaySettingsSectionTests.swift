import Foundation
import Testing
@testable import SettingsPresentation

/// Settings → Today (AUR-48 PQ1): the "Show only unread" row's copy, its String Catalog entries and
/// the identifier UI tests and VoiceOver users reach it by.
struct TodaySettingsSectionTests {
  private static let catalogURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // SettingsPresentationTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()
    .appending(path: "Apps/Pulse/Localizable.xcstrings")

  /// `key → English` for plain strings in the app's catalog.
  private static func catalog() throws -> [String: String] {
    struct Catalog: Decodable {
      struct Entry: Decodable {
        struct Localization: Decodable {
          struct StringUnit: Decodable { let value: String }
          let stringUnit: StringUnit?
        }
        let localizations: [String: Localization]?
      }
      let strings: [String: Entry]
    }
    let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: catalogURL))
    return catalog.strings.compactMapValues { $0.localizations?["en"]?.stringUnit?.value }
  }

  @Test func readsInPlainEnglish() {
    #expect(TodaySettingsCopy.sectionTitle == "Today")
    #expect(TodaySettingsCopy.unreadOnlyLabel == "Show only unread")
    #expect(TodaySettingsCopy.unreadOnlyFooter == "Turn off to also see stories you’ve already read on Today.")
  }

  @Test func everyStringIsInTheAppCatalogWithTheSameEnglish() throws {
    let catalog = try Self.catalog()
    for (key, english) in TodaySettingsCopy.all {
      #expect(catalog[key] == english, "\(key)")
    }
    #expect(Set(TodaySettingsCopy.all.map(\.key)) == Set(catalog.keys.filter { $0.hasPrefix("settings.today.") }))
  }

  @Test func theToggleHasAStableIdentifier() {
    #expect(TodaySettingsAccessibilityID.unreadOnly == "settings.today.unreadOnly")
  }
}
