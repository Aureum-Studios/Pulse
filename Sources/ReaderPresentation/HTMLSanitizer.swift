import Foundation

/// Allowlist sanitizer for feed/article HTML shown in the reader (AUR-36).
///
/// Keeps structure, text, images and links; drops scripts, styles, embeds, forms, comments,
/// event handlers and every attribute not on the allowlist. URLs are resolved against the
/// article URL and must be `http(s)` (links may also be `mailto:`/`tel:`). Images get
/// `loading="lazy"`; lazy-loader `data-src` style attributes are promoted to `src`; 1×1 and
/// known tracker images are removed. No full-text extraction: only the given fragment is cleaned.
public enum HTMLSanitizer {
  public static func sanitize(_ html: String, baseURL: URL?) -> String {
    var parser = Parser(input: Array(html.unicodeScalars), baseURL: baseURL)
    parser.run()
    return parser.output
  }

  // MARK: - Policy

  /// Elements kept (with allowlisted attributes). Anything else not dropped is unwrapped.
  static let allowedAttributes: [String: [String]] = [
    "a": ["href", "title"],
    "img": ["src", "alt", "title", "width", "height"],
    "td": ["colspan", "rowspan"], "th": ["colspan", "rowspan", "scope"],
    "ol": ["start", "reversed"],
    "abbr": ["title"], "time": ["datetime"],
    "p": [], "br": [], "hr": [], "div": [], "span": [], "section": [], "article": [],
    "header": [], "footer": [], "main": [], "aside": [], "nav": [],
    "h1": [], "h2": [], "h3": [], "h4": [], "h5": [], "h6": [],
    "blockquote": [], "q": [], "cite": [], "pre": [], "code": [], "kbd": [], "samp": [], "var": [],
    "em": [], "strong": [], "b": [], "i": [], "u": [], "s": [], "del": [], "ins": [], "mark": [],
    "small": [], "sub": [], "sup": [], "wbr": [], "bdi": [], "bdo": [],
    "ul": [], "li": [], "dl": [], "dt": [], "dd": [],
    "figure": [], "figcaption": [], "picture": [], "details": [], "summary": [],
    "table": [], "thead": [], "tbody": [], "tfoot": [], "tr": [], "caption": [],
    "colgroup": [], "col": [],
  ]
  static let globalAttributes = ["dir", "lang"]
  static let voidElements: Set<String> = ["br", "hr", "img", "wbr", "col"]

  /// Removed together with everything inside them.
  static let droppedWithContent: Set<String> = [
    "script", "style", "iframe", "frame", "frameset", "object", "applet", "noscript", "noembed",
    "form", "select", "textarea", "button", "datalist", "template", "svg", "math", "canvas",
    "head", "title", "xmp", "dialog",
  ]
  /// Content is raw text up to the matching end tag (must not be tokenized).
  static let rawText: Set<String> = [
    "script", "style", "iframe", "noscript", "noembed", "textarea", "title", "xmp",
  ]
  /// Void-ish elements removed outright.
  static let droppedVoid: Set<String> = [
    "input", "link", "meta", "base", "embed", "param", "source", "track", "keygen", "option",
  ]
  static let lazySourceAttributes = ["data-src", "data-lazy-src", "data-original", "data-url"]
  static let trackerHosts = [
    "doubleclick.net", "google-analytics.com", "pixel.wp.com", "stats.wordpress.com",
    "pixel.quantserve.com", "feeds.feedblitz.com", "pixel.mathtag.com",
  ]

  static func safeURL(_ raw: String, baseURL: URL?, schemes: Set<String>) -> URL? {
    // Browsers ignore ASCII whitespace/control characters inside URLs (`java\tscript:`).
    let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F }))
    guard !cleaned.isEmpty, let url = URL(string: cleaned, relativeTo: baseURL)?.absoluteURL,
      let scheme = url.scheme?.lowercased(), schemes.contains(scheme)
    else { return nil }
    return url
  }

  static func isTracker(_ url: URL, width: String?, height: String?) -> Bool {
    if let w = width.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
      let h = height.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), w <= 1, h <= 1
    {
      return true
    }
    let host = url.host?.lowercased() ?? ""
    if trackerHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
    if host.hasSuffix("feedburner.com"), url.path.contains("/~r/") || url.path.contains("/~ff/") { return true }
    return false
  }

  // MARK: - Tokenizer

  struct Parser {
    let input: [Unicode.Scalar]
    let baseURL: URL?
    var i = 0
    var output = ""
    /// Name and nesting depth of the element being dropped, if any.
    var dropping: (name: String, depth: Int)?

    init(input: [Unicode.Scalar], baseURL: URL?) {
      self.input = input
      self.baseURL = baseURL
    }

    mutating func run() {
      while i < input.count {
        let c = input[i]
        if c == "<" {
          parseMarkup()
        } else {
          if dropping == nil { output.unicodeScalars.append(c) }
          i += 1
        }
      }
    }

    func peek(_ offset: Int) -> Unicode.Scalar? {
      i + offset < input.count ? input[i + offset] : nil
    }

    func starts(with s: String, at index: Int) -> Bool {
      var j = index
      for ch in s.unicodeScalars {
        guard j < input.count, lower(input[j]) == ch else { return false }
        j += 1
      }
      return true
    }

    mutating func skip(past terminator: String) {
      while i < input.count, !starts(with: terminator, at: i) { i += 1 }
      i = min(input.count, i + terminator.unicodeScalars.count)
    }

    mutating func parseMarkup() {
      if starts(with: "<!--", at: i) { i += 4; skip(past: "-->"); return }
      guard let next = peek(1) else { emitText("&lt;"); i += 1; return }
      if next == "!" || next == "?" { skip(past: ">"); return }
      let closing = next == "/"
      let nameStart = i + (closing ? 2 : 1)
      guard nameStart < input.count, isASCIILetter(input[nameStart]) else {
        emitText("&lt;"); i += 1; return
      }
      i = nameStart
      var name = ""
      while i < input.count, isNameChar(input[i]) { name.unicodeScalars.append(lower(input[i])); i += 1 }
      let attributes = parseAttributes()
      closing ? handleClose(name) : handleOpen(name, attributes)
    }

    /// Parses attributes up to and including `>`. Names are lowercased; values entity-decoded.
    mutating func parseAttributes() -> [(String, String)] {
      var result: [(String, String)] = []
      while i < input.count {
        let c = input[i]
        if c == ">" { i += 1; break }
        if isSpace(c) || c == "/" { i += 1; continue }
        var name = ""
        while i < input.count, !isSpace(input[i]), input[i] != "=", input[i] != ">", input[i] != "/" || name.isEmpty {
          name.unicodeScalars.append(lower(input[i])); i += 1
        }
        while i < input.count, isSpace(input[i]) { i += 1 }
        var value = ""
        if i < input.count, input[i] == "=" {
          i += 1
          while i < input.count, isSpace(input[i]) { i += 1 }
          if i < input.count, input[i] == "\"" || input[i] == "'" {
            let quote = input[i]; i += 1
            while i < input.count, input[i] != quote { value.unicodeScalars.append(input[i]); i += 1 }
            i += 1
          } else {
            while i < input.count, !isSpace(input[i]), input[i] != ">" { value.unicodeScalars.append(input[i]); i += 1 }
          }
        }
        if !name.isEmpty, !result.contains(where: { $0.0 == name }) {
          result.append((name, HTMLEntityDecoder.decode(value)))
        }
      }
      return result
    }

    mutating func handleOpen(_ name: String, _ attributes: [(String, String)]) {
      if HTMLSanitizer.rawText.contains(name) {
        // Skip raw content to the matching end tag regardless of drop state.
        while i < input.count, !starts(with: "</" + name, at: i) { i += 1 }
        if i < input.count { i += 2 + name.unicodeScalars.count; _ = parseAttributes() }
        return
      }
      if var d = dropping {
        if d.name == name { d.depth += 1; dropping = d }
        return
      }
      if HTMLSanitizer.droppedWithContent.contains(name) { dropping = (name, 1); return }
      if HTMLSanitizer.droppedVoid.contains(name) { return }
      guard let allowed = HTMLSanitizer.allowedAttributes[name] else { return }  // unwrap

      let attrs = Dictionary(attributes, uniquingKeysWith: { a, _ in a })
      var kept: [(String, String)] = []
      for key in allowed + HTMLSanitizer.globalAttributes {
        guard var value = attrs[key] else { continue }
        switch key {
        case "href":
          guard let url = HTMLSanitizer.safeURL(value, baseURL: baseURL, schemes: ["http", "https", "mailto", "tel"]) else { continue }
          value = url.absoluteString
        case "src":
          continue  // handled below for img
        case "dir":
          guard ["ltr", "rtl", "auto"].contains(value.lowercased()) else { continue }
          value = value.lowercased()
        default: break
        }
        kept.append((key, value))
      }

      if name == "img" {
        var candidates: [String] = []
        if let src = attrs["src"], !src.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("data:") {
          candidates.append(src)
        }
        candidates += HTMLSanitizer.lazySourceAttributes.compactMap { attrs[$0] }
        let base = baseURL
        guard let url = candidates.lazy.compactMap({ HTMLSanitizer.safeURL($0, baseURL: base, schemes: ["http", "https"]) }).first,
          !HTMLSanitizer.isTracker(url, width: attrs["width"], height: attrs["height"])
        else { return }
        kept.insert(("src", url.absoluteString), at: 0)
        kept += [("loading", "lazy"), ("decoding", "async")]
      }

      output += "<" + name
      for (key, value) in kept { output += " \(key)=\"\(HTMLSanitizer.escapeAttribute(value))\"" }
      output += ">"
    }

    mutating func handleClose(_ name: String) {
      if var d = dropping {
        if d.name == name {
          d.depth -= 1
          dropping = d.depth == 0 ? nil : d
        }
        return
      }
      guard HTMLSanitizer.allowedAttributes[name] != nil, !HTMLSanitizer.voidElements.contains(name) else { return }
      output += "</\(name)>"
    }

    mutating func emitText(_ s: String) { if dropping == nil { output += s } }

    func lower(_ c: Unicode.Scalar) -> Unicode.Scalar {
      (c.value >= 65 && c.value <= 90) ? Unicode.Scalar(c.value + 32)! : c
    }
    func isASCIILetter(_ c: Unicode.Scalar) -> Bool {
      (c.value >= 65 && c.value <= 90) || (c.value >= 97 && c.value <= 122)
    }
    func isNameChar(_ c: Unicode.Scalar) -> Bool {
      isASCIILetter(c) || (c.value >= 48 && c.value <= 57) || c == "-" || c == ":" || c == "_"
    }
    func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\n" || c == "\t" || c == "\r" || c == "\u{0C}" }
  }

  static func escapeAttribute(_ s: String) -> String {
    var out = ""
    for c in s.unicodeScalars {
      switch c {
      case "&": out += "&amp;"
      case "\"": out += "&quot;"
      case "<": out += "&lt;"
      case ">": out += "&gt;"
      default: out.unicodeScalars.append(c)
      }
    }
    return out
  }
}

/// Minimal HTML character-reference decoder for attribute values.
enum HTMLEntityDecoder {
  static let named: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
    "colon": ":", "tab": "\t", "newline": "\n",
  ]

  static func decode(_ s: String) -> String {
    guard s.contains("&") else { return s }
    var out = ""
    var rest = Substring(s)
    while let amp = rest.firstIndex(of: "&") {
      out += rest[..<amp]
      let after = rest[rest.index(after: amp)...]
      if let semi = after.prefix(12).firstIndex(of: ";") {
        let ref = after[..<semi]
        if let decoded = decodeReference(String(ref)) {
          out += decoded
          rest = after[after.index(after: semi)...]
          continue
        }
      }
      out += "&"
      rest = after
    }
    return out + rest
  }

  static func decodeReference(_ ref: String) -> String? {
    if ref.hasPrefix("#") {
      let body = ref.dropFirst()
      let value = body.lowercased().hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body, radix: 10)
      return value.flatMap(Unicode.Scalar.init).map { String($0) }
    }
    return named[ref.lowercased()]
  }
}
