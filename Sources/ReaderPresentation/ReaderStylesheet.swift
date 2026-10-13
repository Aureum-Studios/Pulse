import Foundation

/// Content text direction for the reader document (`<html dir>`).
public enum TextDirection: String, Sendable, Equatable {
  case leftToRight = "ltr"
  case rightToLeft = "rtl"
  case auto

  /// Direction of the first strong character in the text content (tags ignored).
  public static func detect(in html: String) -> TextDirection {
    var inTag = false
    for scalar in html.unicodeScalars {
      if scalar == "<" { inTag = true; continue }
      if scalar == ">" { inTag = false; continue }
      if inTag { continue }
      if isRTL(scalar) { return .rightToLeft }
      if scalar.properties.isAlphabetic { return .leftToRight }
    }
    return .auto
  }

  static func isRTL(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
    default: false
    }
  }
}

/// Shared reader CSS: user text size × Dynamic Type, light/dark, and direction-aware layout.
public struct ReaderStylesheet: Sendable, Equatable {
  public static let baseBodySize = 17.0
  public static let textSizeRange = 0.5...3.0

  /// `Settings.textSize` multiplier (1.0 = default).
  public var textSize: Double
  /// Platform Dynamic Type multiplier relative to the default body size (1.0 = Large).
  public var dynamicTypeScale: Double

  public init(textSize: Double = 1.0, dynamicTypeScale: Double = 1.0) {
    self.textSize = textSize
    self.dynamicTypeScale = dynamicTypeScale
  }

  public var baseFontSize: Double {
    let size = min(max(textSize, Self.textSizeRange.lowerBound), Self.textSizeRange.upperBound)
    return (Self.baseBodySize * size * max(dynamicTypeScale, 0.1) * 100).rounded() / 100
  }

  public var css: String {
    let px = Self.format(baseFontSize)
    return """
      :root { color-scheme: light dark; --text: #1c1c1e; --secondary: #6c6c70; --bg: #ffffff;
        --link: #0a64d8; --rule: #d1d1d6; --code-bg: #f2f2f7; }
      @media (prefers-color-scheme: dark) {
        :root { --text: #f2f2f7; --secondary: #a1a1a6; --bg: #000000; --link: #4da3ff;
          --rule: #3a3a3c; --code-bg: #1c1c1e; }
      }
      html { -webkit-text-size-adjust: none; text-size-adjust: none; }
      body { font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif;
        font-size: \(px)px; line-height: 1.5; color: var(--text); background: var(--bg);
        margin: 0; padding: 0 16px 32px; overflow-wrap: break-word; word-wrap: break-word; }
      a { color: var(--link); }
      img, picture, video { max-width: 100%; height: auto; }
      figure { margin: 1em 0; } figcaption { color: var(--secondary); font-size: 0.85em; }
      blockquote { margin: 1em 0; padding-inline-start: 1em; border-inline-start: 3px solid var(--rule);
        color: var(--secondary); }
      ul, ol { padding-inline-start: 1.5em; }
      pre, code { font-family: ui-monospace, Menlo, monospace; font-size: 0.9em; background: var(--code-bg); }
      pre { padding: 0.75em; overflow-x: auto; direction: ltr; text-align: start; }
      table { border-collapse: collapse; display: block; overflow-x: auto; }
      td, th { border: 1px solid var(--rule); padding: 0.25em 0.5em; text-align: start; }
      hr { border: 0; border-top: 1px solid var(--rule); }
      """
  }

  static func format(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value)) : String(value)
  }
}

/// Builds the full HTML document loaded into the reader web view.
public enum ReaderDocument {
  /// Scripts are disallowed by CSP as defence in depth (the web view also disables JavaScript).
  public static let contentSecurityPolicy =
    "default-src 'none'; img-src https: http: data:; media-src https: http:; style-src 'unsafe-inline'; script-src 'none'; form-action 'none'"

  /// - Parameter body: Already-sanitized HTML (see ``HTMLSanitizer``).
  public static func html(body: String, baseURL: URL?, direction: TextDirection, stylesheet: ReaderStylesheet) -> String {
    let base = baseURL.map { "<base href=\"\(HTMLSanitizer.escapeAttribute($0.absoluteString))\">" } ?? ""
    return """
      <!DOCTYPE html>
      <html dir="\(direction.rawValue)">
      <head>
      <meta charset="utf-8">
      <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      \(base)
      <style>\(stylesheet.css)</style>
      </head>
      <body>\(body)</body>
      </html>
      """
  }
}

/// Where a tapped link in article content should open.
public enum ReaderLinkPolicy {
  public enum Route: Sendable, Equatable {
    case inAppBrowser
    case external
    case ignore
  }

  public static func route(_ url: URL, preferInApp: Bool) -> Route {
    switch url.scheme?.lowercased() {
    case "http", "https": preferInApp ? .inAppBrowser : .external
    case "mailto", "tel": .external
    default: .ignore
    }
  }
}
