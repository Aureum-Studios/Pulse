import Foundation

extension HTMLSanitizer {
  /// Whether `html` shows anything in the reader: decided on the sanitizer's own output, so it
  /// agrees with what is rendered. Readable means visible text or an image that survived sanitizing
  /// (media/embeds, tracker or unsafe images, comments, styles and scripts are all removed).
  public static func hasReadableContent(_ html: String, baseURL: URL?) -> Bool {
    let sanitized = sanitize(html, baseURL: baseURL)
    // Sanitizer output is well-formed: attribute values are escaped, so `>` only closes a tag.
    var text = ""
    var tagName: String?  // non-nil while inside a tag; collects the name until a space, `/` or `>`
    var nameDone = false
    for scalar in sanitized.unicodeScalars {
      if var name = tagName {
        if scalar == ">" {
          if name.lowercased() == "img" { return true }
          tagName = nil
        } else if !nameDone, scalar == " " || scalar == "/" && !name.isEmpty {
          nameDone = true
        } else if !nameDone {
          name.unicodeScalars.append(scalar)
          tagName = name
        }
      } else if scalar == "<" {
        tagName = ""
        nameDone = false
      } else {
        text.unicodeScalars.append(scalar)
      }
    }
    return containsVisibleText(text)
  }

  /// Entity-decoded text with anything besides whitespace / invisible spacing left.
  static func containsVisibleText(_ raw: String) -> Bool {
    var text = raw
    for alias in blankEntityAliases { text = text.replacingOccurrences(of: alias, with: " ", options: .caseInsensitive) }
    return HTMLEntityDecoder.decode(text).unicodeScalars.contains { !invisible.contains($0) }
  }

  /// Blank-space references the attribute decoder doesn't cover: the long `&nbsp;` name, the legacy
  /// no-semicolon `&nbsp`, typographic spaces, zero-width joiners/space and the soft hyphen.
  private static let blankEntityAliases = [
    "&NonBreakingSpace;", "&nbsp;", "&nbsp",  // longest first
    "&ensp;", "&emsp;", "&thinsp;", "&zwnj;", "&zwj;", "&ZeroWidthSpace;", "&shy;",
  ]

  private static let invisible: CharacterSet =
    .whitespacesAndNewlines.union([  // already includes U+00A0; U+200B listed since Foundation versions differ
      "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{00AD}"])
}
