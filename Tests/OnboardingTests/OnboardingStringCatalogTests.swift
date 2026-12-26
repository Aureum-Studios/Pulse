import Foundation
import Testing

/// AUR-70: `onboarding.*` copy resolves from `Bundle.main`, so the app's String Catalog must carry
/// every key with the same English text as the source default (and nothing stale).
struct OnboardingStringCatalogTests {
  private static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // OnboardingTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()

  /// `key → English default` from every `NSLocalizedString("onboarding.…", value: "…")` in the module.
  private static func sourceKeys() throws -> [String: String] {
    let directory = repoRoot.appending(path: "Sources/Onboarding").resolvingSymlinksInPath()
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "swift" }
    let pattern = try NSRegularExpression(
      pattern: #"NSLocalizedString\(\s*"(onboarding\.[^"]+)",\s*value:\s*"((?:[^"\\]|\\.)*)""#)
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

  /// `key → English value` from `Apps/Pulse/Localizable.xcstrings`.
  private static func catalogKeys() throws -> [String: String] {
    struct Catalog: Decodable {
      struct Entry: Decodable {
        struct Localization: Decodable {
          struct StringUnit: Decodable { let value: String }
          /// Optional: a plural entry (Today's counted strings, AUR-48) has `variations` instead.
          let stringUnit: StringUnit?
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
      result[item.key] = item.value.localizations?["en"]?.stringUnit?.value
    }
  }

  @Test func everyOnboardingKeyIsInTheAppCatalogWithItsEnglishText() throws {
    let source = try Self.sourceKeys()
    let catalog = try Self.catalogKeys()
    #expect(source.count >= 24)
    for (key, english) in source.sorted(by: { $0.key < $1.key }) {
      #expect(catalog[key] == english, "\(key)")
    }
  }

  @Test func reviewerCalledOutKeysArePresent() throws {
    let catalog = try Self.catalogKeys()
    #expect(catalog["onboarding.loading.progressWithFailures"] == "%1$lld of %2$lld feeds · %3$lld couldn’t be added")
    #expect(catalog["onboarding.finished.announcement"] == "You’re all set")
  }

  @Test func catalogHasNoStaleOnboardingKeys() throws {
    let source = try Self.sourceKeys()
    let stale = try Self.catalogKeys().keys.filter { $0.hasPrefix("onboarding.") && source[$0] == nil }
    #expect(stale.isEmpty, "\(stale.sorted())")
  }
}
