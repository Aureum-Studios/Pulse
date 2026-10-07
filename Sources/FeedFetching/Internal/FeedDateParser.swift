import Foundation

enum FeedDateParser {
  static func parse(_ string: String?) -> Date? {
    guard var raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    while raw.contains("  ") {
      raw = raw.replacingOccurrences(of: "  ", with: " ")
    }

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime]
    if let date = iso.date(from: raw) { return date }

    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = iso.date(from: raw) { return date }

    if let date = date(from: raw, format: "yyyy-MM-dd'T'HH:mm:ssZ") { return date }
    if let date = date(from: raw, format: "yyyy-MM-dd HH:mm:ss") { return date }
    if let date = date(from: raw, format: "EEE, dd MMM yyyy HH:mm:ss zzz") { return date }
    if let date = date(from: raw, format: "EEE, dd MMM yyyy HH:mm zzz") { return date }
    if let date = date(from: raw, format: "EEE, dd MMM yy HH:mm:ss zzz") { return date }

    if let fixed = insertColonInOffset(raw) {
      iso.formatOptions = [.withInternetDateTime]
      if let date = iso.date(from: fixed) { return date }
      if let date = date(from: fixed, format: "yyyy-MM-dd'T'HH:mm:ssZ") { return date }
    }

    return nil
  }

  private static func date(from raw: String, format: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = format
    return formatter.date(from: raw)
  }

  private static func insertColonInOffset(_ raw: String) -> String? {
    guard raw.count >= 5 else { return nil }
    let end = raw.suffix(5)
    let sign = end.first
    guard sign == "+" || sign == "-" else { return nil }
    let digits = end.dropFirst()
    guard digits.count == 4, digits.allSatisfy(\.isNumber) else { return nil }
    let hh = digits.prefix(2)
    let mm = digits.suffix(2)
    return String(raw.dropLast(5)) + "\(sign!)\(hh):\(mm)"
  }
}
