import ReaderPresentation

/// Settings → Text Size: the synced `Settings.textSize` multiplier, stepped exactly like the
/// reader's own control (``ReaderStylesheet/adjustedTextSize(_:by:)``: 0.1 grid, 0.5–3.0).
public enum TextSizeSetting {
  public static let defaultValue = 1.0

  public static func larger(than value: Double) -> Double {
    ReaderStylesheet.adjustedTextSize(value, by: 1)
  }

  public static func smaller(than value: Double) -> Double {
    ReaderStylesheet.adjustedTextSize(value, by: -1)
  }

  public static func canEnlarge(_ value: Double) -> Bool { larger(than: value) != normalized(value) }
  public static func canShrink(_ value: Double) -> Bool { smaller(than: value) != normalized(value) }
  public static func isDefault(_ value: Double) -> Bool { normalized(value) == defaultValue }

  /// "120%". Non-finite values read as the default.
  public static func percentText(_ value: Double) -> String {
    "\(Int((normalized(value) * 100).rounded()))%"
  }

  /// The multiplier to render the Settings sample at.
  public static func normalizedForDisplay(_ value: Double) -> Double { normalized(value) }

  /// The value as the control treats it: on the grid, in range.
  static func normalized(_ value: Double) -> Double {
    ReaderStylesheet.adjustedTextSize(value, by: 0)
  }
}
