import Foundation

enum URLResolution {
  static func resolve(_ string: String?, against base: URL) -> URL? {
    guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    return URL(string: raw, relativeTo: base)?.absoluteURL
  }
}
