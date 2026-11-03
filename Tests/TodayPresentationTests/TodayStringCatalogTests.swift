import Foundation
import Testing

/// AUR-48: `today.*` copy resolves from `Bundle.main`, so the app's String Catalog must carry
/// every key with the same English text as the source default (and nothing stale).
struct TodayStringCatalogTests {
  private static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // TodayPresentationTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()

  /// `key → English default` from every `NSLocalizedString("today.…", value: "…")` in the module.
  private static func sourceKeys() throws -> [String: String] {
    let directory = repoRoot.appending(path: "Sources/TodayPresentation").resolvingSymlinksInPath()
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "swift" }
    let pattern = try NSRegularExpression(
      pattern: #"NSLocalizedString\(\s*"(today\.[^"]+)",\s*value:\s*"((?:[^"\\]|\\.)*)""#)
    var keys: [String: String] = [:]
    for file in files {
      let source = try String(contentsOf: file, encoding: .utf8)
      let range = NSRange(source.startIndex..., in: source)
      for match in pattern.matches(in: source, range: range) {
        guard let key = Range(match.range(at: 1), in: source), let value = Range(match.range(at: 2), in: source)
        else { continue }
        keys[String(source[key])] = String(source[value])
      }
    }
    return keys
  }

  /// One catalog entry's English text: a plain string, or plural variations (`one`, `other`, …).
  struct English: Equatable {
    var value: String?
    var plural: [String: String]
  }

  /// `key → English text` from `Apps/Pulse/Localizable.xcstrings`.
  private static func catalogKeys() throws -> [String: English] {
    struct Catalog: Decodable {
      struct Entry: Decodable {
        struct StringUnit: Decodable { let value: String }
        struct Localization: Decodable {
          struct Variations: Decodable {
            struct Variant: Decodable { let stringUnit: StringUnit }
            let plural: [String: Variant]?
          }
          let stringUnit: StringUnit?
          let variations: Variations?
        }
        let localizations: [String: Localization]?
      }
      let sourceLanguage: String
      let strings: [String: Entry]
    }
    let data = try Data(contentsOf: repoRoot.appending(path: "Apps/Pulse/Localizable.xcstrings"))
    let catalog = try JSONDecoder().decode(Catalog.self, from: data)
    #expect(catalog.sourceLanguage == "en")
    return catalog.strings.reduce(into: [:]) { result, item in
      guard let english = item.value.localizations?["en"] else { return }
      result[item.key] = English(
        value: english.stringUnit?.value,
        plural: english.variations?.plural?.mapValues(\.stringUnit.value) ?? [:])
    }
  }

  /// What the app shows for `count` in English: the catalog's `one` / `other` variation, formatted.
  private static func englishPlural(_ key: String, _ count: Int) throws -> String {
    let plural = try #require(try catalogKeys()[key]?.plural)
    let format = try #require(count == 1 ? plural["one"] : plural["other"])
    return String(format: format, count)
  }

  @Test func everyTodayKeyIsInTheAppCatalogWithItsEnglishText() throws {
    let source = try Self.sourceKeys()
    let catalog = try Self.catalogKeys()
    #expect(source.count >= 20)
    for (key, english) in source.sorted(by: { $0.key < $1.key }) {
      let entry = catalog[key]
      // A plural key's source default is its `other` form (what shows with no catalog).
      #expect((entry?.plural.isEmpty ?? true ? entry?.value : entry?.plural["other"]) == english, "\(key)")
    }
  }

  @Test func catalogHasNoStaleTodayKeys() throws {
    let source = try Self.sourceKeys()
    let stale = try Self.catalogKeys().keys.filter { $0.hasPrefix("today.") && source[$0] == nil }
    #expect(stale.isEmpty, "\(stale.sorted())")
  }

  /// Counts go through plural variations (one rule per language), never a `count == 1` branch.
  @Test func everyCountedTodayStringHasPluralVariations() throws {
    let catalog = try Self.catalogKeys()
    let counted = try Self.sourceKeys().filter { $0.value.contains("%lld") }
    #expect(Set(counted.keys) == ["today.newStories", "today.section.more", "today.refreshFailed.some"])
    for key in counted.keys.sorted() {
      let plural = catalog[key]?.plural ?? [:]
      #expect(plural["one"] != nil && plural["other"] != nil, "\(key)")
      #expect(catalog[key]?.value == nil, "\(key): a plural key has no plain string too")
    }
  }

  @Test func pluralsReadNaturallyInEnglish() throws {
    #expect(try Self.englishPlural("today.newStories", 1) == "1 new story")
    #expect(try Self.englishPlural("today.newStories", 3) == "3 new stories")
    #expect(try Self.englishPlural("today.section.more", 1) == "+1 more in Following")
    #expect(try Self.englishPlural("today.section.more", 4) == "+4 more in Following")
    #expect(try Self.englishPlural("today.refreshFailed.some", 1) == "1 feed couldn’t refresh. Try again in a moment.")
    #expect(try Self.englishPlural("today.refreshFailed.some", 2) == "2 feeds couldn’t refresh. Try again in a moment.")
  }
}
