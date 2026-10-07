import Foundation

/// Shared HTTP defaults for Pulse feed requests.
public enum HTTPDefaults {
  /// Descriptive User-Agent identifying Pulse / Aureum Studios.
  public static let userAgent = "Pulse/0.1 (+https://studios.aureum.pulse; studios.aureum.pulse)"

  /// Default request timeout in seconds.
  public static let requestTimeout: TimeInterval = 30
}
