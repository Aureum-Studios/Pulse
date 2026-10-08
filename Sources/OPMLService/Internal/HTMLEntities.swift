import Foundation

/// Named character references beyond XML's five, for OPML written by HTML-minded tools.
enum HTMLEntities {
  static let xmlPredefined: Set<String> = ["amp", "lt", "gt", "quot", "apos"]

  /// Name → Unicode scalar value. Latin-1 (160–255) plus common typography.
  static let table: [String: UInt32] = {
    let latin1 = [
      "nbsp", "iexcl", "cent", "pound", "curren", "yen", "brvbar", "sect", "uml", "copy", "ordf",
      "laquo", "not", "shy", "reg", "macr", "deg", "plusmn", "sup2", "sup3", "acute", "micro",
      "para", "middot", "cedil", "sup1", "ordm", "raquo", "frac14", "frac12", "frac34", "iquest",
      "Agrave", "Aacute", "Acirc", "Atilde", "Auml", "Aring", "AElig", "Ccedil", "Egrave",
      "Eacute", "Ecirc", "Euml", "Igrave", "Iacute", "Icirc", "Iuml", "ETH", "Ntilde", "Ograve",
      "Oacute", "Ocirc", "Otilde", "Ouml", "times", "Oslash", "Ugrave", "Uacute", "Ucirc", "Uuml",
      "Yacute", "THORN", "szlig", "agrave", "aacute", "acirc", "atilde", "auml", "aring", "aelig",
      "ccedil", "egrave", "eacute", "ecirc", "euml", "igrave", "iacute", "icirc", "iuml", "eth",
      "ntilde", "ograve", "oacute", "ocirc", "otilde", "ouml", "divide", "oslash", "ugrave",
      "uacute", "ucirc", "uuml", "yacute", "thorn", "yuml",
    ]
    var table: [String: UInt32] = [
      "amp": 38, "lt": 60, "gt": 62, "quot": 34, "apos": 39,
      "OElig": 338, "oelig": 339, "Scaron": 352, "scaron": 353, "Yuml": 376, "fnof": 402,
      "circ": 710, "tilde": 732, "ensp": 8194, "emsp": 8195, "thinsp": 8201, "zwnj": 8204,
      "zwj": 8205, "lrm": 8206, "rlm": 8207, "ndash": 8211, "mdash": 8212, "lsquo": 8216,
      "rsquo": 8217, "sbquo": 8218, "ldquo": 8220, "rdquo": 8221, "bdquo": 8222, "dagger": 8224,
      "Dagger": 8225, "bull": 8226, "hellip": 8230, "permil": 8240, "prime": 8242, "Prime": 8243,
      "lsaquo": 8249, "rsaquo": 8250, "euro": 8364, "trade": 8482, "larr": 8592, "rarr": 8594,
      "hearts": 9829,
    ]
    for (offset, name) in latin1.enumerated() {
      table[name] = 160 + UInt32(offset)
    }
    return table
  }()

  static func isValidXMLScalar(_ value: UInt32) -> Bool {
    switch value {
    case 0x9, 0xA, 0xD: return true
    case 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
    default: return false
    }
  }

  /// Decodes one level of `&name;`, `&#NN;`, `&#xHH;` (for double-escaped titles/URLs).
  /// Unknown references are left as-is.
  static func decode(_ string: String) -> String {
    guard string.contains("&") else { return string }
    let scalars = Array(string.unicodeScalars)
    var output = String.UnicodeScalarView()
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      if scalar == "&", let (decoded, length) = reference(in: scalars, at: index) {
        output.append(decoded)
        index += length
      } else {
        output.append(scalar)
        index += 1
      }
    }
    return String(output)
  }

  /// Parses a complete character reference starting at `start` (which must be `&`).
  /// Returns the decoded scalar and the reference length including `&` and `;`.
  static func reference(in scalars: [Unicode.Scalar], at start: Int) -> (Unicode.Scalar, Int)? {
    guard let body = referenceBody(in: scalars, at: start) else { return nil }
    let length = body.count + 2
    if body.hasPrefix("#") {
      guard let value = numericValue(body), isValidXMLScalar(value),
            let decoded = Unicode.Scalar(value)
      else { return nil }
      return (decoded, length)
    }
    guard let value = table[body], let decoded = Unicode.Scalar(value) else { return nil }
    return (decoded, length)
  }

  /// The text between `&` and `;` if it is shaped like a reference (`[A-Za-z0-9#]{1,32}`).
  static func referenceBody(in scalars: [Unicode.Scalar], at start: Int) -> String? {
    var index = start + 1
    var body = String.UnicodeScalarView()
    while index < scalars.count, index - start <= 33 {
      let scalar = scalars[index]
      if scalar == ";" {
        return body.isEmpty ? nil : String(body)
      }
      guard scalar.isASCII, scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "#"
      else { return nil }
      body.append(scalar)
      index += 1
    }
    return nil
  }

  static func numericValue(_ body: String) -> UInt32? {
    let digits = body.dropFirst()
    if digits.first == "x" || digits.first == "X" {
      return UInt32(digits.dropFirst(), radix: 16)
    }
    return UInt32(digits, radix: 10)
  }
}
