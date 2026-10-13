import Foundation

/// Content text direction for the reader document (`<html dir>`).
public enum TextDirection: String, Sendable, Equatable {
  case leftToRight = "ltr"
  case rightToLeft = "rtl"
  case auto

  /// Direction of the first strong character in the text content. Tags are ignored; character
  /// references are decoded (`&#1605;` counts as Arabic), and unknown named ones are skipped so
  /// `&nbsp;`/`&quot;` never count as Latin letters.
  public static func detect(in html: String) -> TextDirection {
    let scalars = Array(html.unicodeScalars)
    var i = 0
    var inTag = false
    while i < scalars.count {
      let scalar = scalars[i]
      i += 1
      if scalar == "<" { inTag = true; continue }
      if scalar == ">" { inTag = false; continue }
      if inTag { continue }
      var candidates = [scalar]
      if scalar == "&", let (decoded, length) = characterReference(in: scalars, at: i) {
        candidates = Array(decoded.unicodeScalars)
        i += length
      }
      for c in candidates {
        if isRTL(c) { return .rightToLeft }
        if c.properties.isAlphabetic { return .leftToRight }
      }
    }
    return .auto
  }

  /// A reference body after `&`: `name;`, `#123;` or `#x7B;`. Returns its text ("" if unknown)
  /// and the number of scalars consumed, or nil if this `&` doesn't start a reference.
  static func characterReference(in s: [Unicode.Scalar], at start: Int) -> (String, Int)? {
    var j = start
    var ref = ""
    while j < s.count, j - start < 32 {
      let c = s[j]
      if c == ";" {
        guard !ref.isEmpty else { return nil }
        return (HTMLEntityDecoder.decodeReference(ref) ?? "", j - start + 1)
      }
      guard c == "#" || (c.isASCII && c.properties.isAlphabetic) || (c.value >= 48 && c.value <= 57) else { return nil }
      ref.unicodeScalars.append(c)
      j += 1
    }
    return nil
  }

  static func isRTL(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
    default: false
    }
  }
}
