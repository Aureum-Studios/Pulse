/// The adaptive card grid (AUR-48). The hero always spans the full width.
public enum TodayGridMetrics {
  public static func columns(forWidth width: Double) -> Int {
    switch width {
    case ..<600: 1
    case ..<1000: 2
    default: 3
    }
  }
}
