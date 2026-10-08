import Foundation

/// Turns arbitrary OPML-ish bytes into UTF-8 XML that `XMLParser` will accept as far as possible.
enum OPMLInputSanitizer {
  /// Decodes bytes (BOM / declared encoding / UTF-8 / Windows-1252 / Latin-1) and repairs markup.
  static func sanitizedUTF8(from data: Data) -> Data? {
    guard let text = decodeText(data) else { return nil }
    let repaired = repair(text)
    guard repaired.contains("<") else { return nil }
    return Data(repaired.utf8)
  }

  static func hasClosingRoot(_ xml: Data) -> Bool {
    String(decoding: xml.suffix(64), as: UTF8.self).range(of: "</opml>", options: .caseInsensitive) != nil
  }

  // MARK: - Decoding

  static func decodeText(_ data: Data) -> String? {
    let bytes = [UInt8](data.prefix(4))
    if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
      return String(decoding: data.dropFirst(3), as: UTF8.self)
    }
    if bytes.starts(with: [0xFF, 0xFE]) {
      return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
    }
    if bytes.starts(with: [0xFE, 0xFF]) {
      return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
    }
    if bytes.count >= 2, bytes[0] != 0, bytes[1] == 0 {
      return String(data: data, encoding: .utf16LittleEndian)
    }
    if bytes.count >= 2, bytes[0] == 0, bytes[1] != 0 {
      return String(data: data, encoding: .utf16BigEndian)
    }
    if let utf8 = String(data: data, encoding: .utf8) {
      return utf8
    }
    if let declared = declaredEncoding(data), let text = String(data: data, encoding: declared) {
      return text
    }
    return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
  }

  private static func declaredEncoding(_ data: Data) -> String.Encoding? {
    let head = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
    guard head.contains("<?xml"), let range = head.range(of: "encoding=") else { return nil }
    let label = head[range.upperBound...]
      .drop(while: { $0 == "\"" || $0 == "'" })
      .prefix(while: { $0 != "\"" && $0 != "'" && $0 != "?" && !$0.isWhitespace })
    switch label {
    case "iso-8859-1", "latin1", "latin-1", "iso8859-1": return .isoLatin1
    case "windows-1252", "cp1252": return .windowsCP1252
    case "us-ascii", "ascii": return .ascii
    case "macintosh", "x-mac-roman": return .macOSRoman
    default: return nil
    }
  }

  // MARK: - Markup repair

  static func repair(_ text: String) -> String {
    var body = Substring(text)

    // BOM(s) / whitespace / junk before the first tag.
    if let firstTag = body.firstIndex(of: "<") {
      body = body[firstTag...]
    }
    // We re-encode as UTF-8, so a declared encoding would now lie. Drop the declaration.
    if body.hasPrefix("<?xml"), let end = body.range(of: "?>") {
      body = body[end.upperBound...]
    }
    // A DOCTYPE could reference external/HTML DTDs; OPML doesn't need one.
    body = Substring(removingDoctype(String(body)))
    // Junk after the root element.
    if let close = body.range(of: "</opml>", options: [.caseInsensitive, .backwards]) {
      body = body[..<close.upperBound]
    }

    return repairEntitiesAndCharacters(String(body))
  }

  private static func removingDoctype(_ text: String) -> String {
    guard let start = text.range(of: "<!DOCTYPE", options: .caseInsensitive) else { return text }
    var depth = 0
    var index = start.upperBound
    while index < text.endIndex {
      switch text[index] {
      case "[": depth += 1
      case "]": depth -= 1
      case ">" where depth <= 0:
        return String(text[..<start.lowerBound]) + String(text[text.index(after: index)...])
      default: break
      }
      index = text.index(after: index)
    }
    return String(text[..<start.lowerBound])
  }

  /// - HTML named entities → numeric references (XML only knows five names).
  /// - Bare `&` → `&amp;`.
  /// - References to / raw characters that are illegal in XML 1.0 → dropped.
  static func repairEntitiesAndCharacters(_ text: String) -> String {
    let scalars = Array(text.unicodeScalars)
    var output = String.UnicodeScalarView()
    output.reserveCapacity(scalars.count)
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      guard scalar == "&" else {
        if HTMLEntities.isValidXMLScalar(scalar.value) {
          output.append(scalar)
        }
        index += 1
        continue
      }

      guard let body = HTMLEntities.referenceBody(in: scalars, at: index) else {
        output.append(contentsOf: "&amp;".unicodeScalars)
        index += 1
        continue
      }
      let length = body.count + 2
      if body.hasPrefix("#") {
        if let value = HTMLEntities.numericValue(body), HTMLEntities.isValidXMLScalar(value) {
          output.append(contentsOf: "&\(body);".unicodeScalars)
        }
        index += length
      } else if HTMLEntities.xmlPredefined.contains(body) {
        output.append(contentsOf: "&\(body);".unicodeScalars)
        index += length
      } else if let value = HTMLEntities.table[body] {
        output.append(contentsOf: "&#\(value);".unicodeScalars)
        index += length
      } else {
        // Unknown name: keep it visible as literal text.
        output.append(contentsOf: "&amp;".unicodeScalars)
        index += 1
      }
    }
    return String(output)
  }
}
