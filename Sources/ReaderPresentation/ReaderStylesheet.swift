import Foundation

/// Shared reader CSS: user text size × Dynamic Type, light/dark, and direction-aware layout.
public struct ReaderStylesheet: Sendable, Equatable {
  public static let baseBodySize = 17.0
  public static let textSizeRange = 0.5...3.0
  /// Dynamic Type multiplier bounds (xSmall … AX5 is roughly 0.8 … 3.1).
  public static let dynamicTypeRange = 0.5...4.0

  /// `Settings.textSize` multiplier (1.0 = default).
  public var textSize: Double
  /// Platform Dynamic Type multiplier relative to the default body size (1.0 = Large).
  public var dynamicTypeScale: Double

  public init(textSize: Double = 1.0, dynamicTypeScale: Double = 1.0) {
    self.textSize = textSize
    self.dynamicTypeScale = dynamicTypeScale
  }

  public var baseFontSize: Double {
    let size = Self.clamped(textSize, to: Self.textSizeRange)
    let scale = Self.clamped(dynamicTypeScale, to: Self.dynamicTypeRange)
    return (Self.baseBodySize * size * scale * 100).rounded() / 100
  }

  /// One text-size control tap.
  public static let textSizeStep = 0.1

  /// New `Settings.textSize` after `steps` taps (±): clamped to ``textSizeRange`` and snapped to
  /// the 0.1 grid, so repeated steps never drift and the persisted value stays tidy.
  public static func adjustedTextSize(_ current: Double, by steps: Int) -> Double {
    let next = clamped(current, to: textSizeRange) + Double(steps) * textSizeStep
    return (clamped(next, to: textSizeRange) * 10).rounded() / 10
  }

  /// Non-finite values (NaN, ±infinity) fall back to 1.0; finite ones are clamped to `range`.
  static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
    guard value.isFinite else { return 1.0 }
    return min(max(value, range.lowerBound), range.upperBound)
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
    guard value.isFinite else { return String(baseBodySize) }
    return value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
  }
}
