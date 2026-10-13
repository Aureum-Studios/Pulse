import Foundation

/// Text with per-locale translations, keyed by BCP-47 identifier (`"en"`, `"es"`, `"pt-BR"`,
/// `"zh-Hant"`).
///
/// Translations live in the catalog data itself (not `Localizable.strings`) so a remote
/// catalog can ship new categories with their names without an app update.
public struct LocalizedText: Hashable, Sendable {
  public static let fallbackLanguage = "en"

  public let translations: [String: String]

  public init(_ translations: [String: String]) {
    self.translations = translations
  }

  /// Resolution order (keys compared case-insensitively, `_` ≡ `-`):
  /// 1. Exact locale identifier.
  /// 2. Script candidates: `lang-Script-Region`, `lang-Script`.
  /// 3. `lang-Region`, then bare `lang`.
  /// 4. Any other translation in the same language, in sorted key order (so `pt_PT` gets `pt-BR`
  ///    rather than English; with a script, same-script keys sort first).
  /// 5. `en`, then the first key alphabetically (deterministic). Empty if no translations.
  public func resolved(for locale: Locale) -> String {
    let normalized = Dictionary(
      translations.map { (Self.key($0.key), $0.value) },
      uniquingKeysWith: { first, _ in first }
    )
    for candidate in Self.candidates(for: locale) {
      if let value = normalized[candidate] { return value }
    }
    if let language = locale.language.languageCode?.identifier.lowercased() {
      let script = locale.language.script?.identifier.lowercased()
      let sameLanguage = normalized.keys
        .filter { $0.split(separator: "-").first.map(String.init) == language }
        .sorted { lhs, rhs in
          let l = script.map { lhs.split(separator: "-").contains(Substring($0)) } ?? false
          let r = script.map { rhs.split(separator: "-").contains(Substring($0)) } ?? false
          return l != r ? l : lhs < rhs
        }
      if let first = sameLanguage.first, let value = normalized[first] { return value }
    }
    if let value = normalized[Self.fallbackLanguage] { return value }
    return normalized.keys.sorted().first.flatMap { normalized[$0] } ?? ""
  }

  private static func key(_ raw: String) -> String {
    raw.replacingOccurrences(of: "_", with: "-").lowercased()
  }

  private static func candidates(for locale: Locale) -> [String] {
    var result = [key(locale.identifier)]
    guard let language = locale.language.languageCode?.identifier else { return result }
    let script = locale.language.script?.identifier
    let region = locale.region?.identifier
    if let script {
      if let region { result.append("\(language)-\(script)-\(region)") }
      result.append("\(language)-\(script)")
    }
    if let region { result.append("\(language)-\(region)") }
    result.append(language)
    return result.map(key)
  }
}
