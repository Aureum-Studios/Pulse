import Foundation

/// Heuristic: response body / content-type looks like HTML worth scanning for alternates.
enum HTMLBodyDetector {
  static func looksLikeHTML(data: Data, contentType: String?) -> Bool {
    if let contentType, contentType.lowercased().contains("html") {
      return true
    }
    // Decode a prefix for sniffing; feeds are usually UTF-8 / ASCII-compatible.
    let prefixLen = min(data.count, 4096)
    guard prefixLen > 0 else { return false }
    let prefix = String(decoding: data.prefix(prefixLen), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = prefix.lowercased()
    if lower.hasPrefix("<!doctype") || lower.hasPrefix("<html") {
      return true
    }
    // Loose: contains a link tag (discovery path still filters feed types).
    if lower.contains("<link") {
      return true
    }
    return false
  }
}
