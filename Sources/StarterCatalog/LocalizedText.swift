import Foundation

/// Text with per-locale translations, keyed by BCP-47 identifier (`"en"`, `"es"`, `"pt-BR"`).
///
/// Translations live in the catalog data itself (not `Localizable.strings`) so a remote
/// catalog can ship new categories with their names without an app update.
public struct LocalizedText: Hashable, Sendable {
  public static let fallbackLanguage = "en"

  public var translations: [String: String]

  public init(_ translations: [String: String]) {
    self.translations = translations
  }

  /// Resolution order: exact identifier (`pt-BR`) → language + region → language (`pt`)
  /// → `en` → first key alphabetically (deterministic).
  public func resolved(for locale: Locale) -> String {
    var candidates: [String] = [locale.identifier.replacingOccurrences(of: "_", with: "-")]
    if let language = locale.language.languageCode?.identifier {
      if let region = locale.region?.identifier {
        candidates.append("\(language)-\(region)")
      }
      candidates.append(language)
    }
    candidates.append(Self.fallbackLanguage)
    let lowered = Dictionary(
      translations.map { ($0.key.lowercased(), $0.value) },
      uniquingKeysWith: { first, _ in first }
    )
    for candidate in candidates {
      if let value = lowered[candidate.lowercased()] { return value }
    }
    return translations.keys.sorted().first.flatMap { translations[$0] } ?? ""
  }
}
