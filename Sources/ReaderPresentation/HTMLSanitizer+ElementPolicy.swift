import Foundation

/// Per-element attribute, URL, image and tracker policy for ``HTMLSanitizer``.
extension HTMLSanitizer {
  static let linkSchemes: Set<String> = ["http", "https", "mailto", "tel"]
  static let imageSchemes: Set<String> = ["http", "https"]

  /// Allowlisted attributes of a kept element, cleaned and in output order, or nil when the whole
  /// element must be dropped (an image without a safe source, or a tracking image).
  static func keptAttributes(
    for name: String, allowed: [String], _ attributes: [(String, String)], baseURL: URL?
  ) -> [(String, String)]? {
    let attrs = Dictionary(attributes, uniquingKeysWith: { first, _ in first })
    var kept: [(String, String)] = []
    for key in allowed + globalAttributes where key != "src" {
      guard let value = attrs[key], let cleaned = cleanedValue(key, value, baseURL: baseURL) else { continue }
      kept.append((key, cleaned))
    }
    guard name == "img" else { return kept }
    guard let src = imageSource(attrs, baseURL: baseURL),
      !isTracker(src, width: attrs["width"], height: attrs["height"])
    else { return nil }
    return [("src", src.absoluteString)] + kept + [("loading", "lazy"), ("decoding", "async")]
  }

  static func cleanedValue(_ key: String, _ value: String, baseURL: URL?) -> String? {
    switch key {
    case "href":
      return safeURL(value, baseURL: baseURL, schemes: linkSchemes)?.absoluteString
    case "dir":
      let dir = value.lowercased()
      return ["ltr", "rtl", "auto"].contains(dir) ? dir : nil
    default:
      return value
    }
  }

  /// `src` unless it is a `data:` placeholder, else the first lazy-loader attribute that is safe.
  static func imageSource(_ attrs: [String: String], baseURL: URL?) -> URL? {
    var candidates: [String] = []
    if let src = attrs["src"], !src.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("data:") {
      candidates.append(src)
    }
    candidates += lazySourceAttributes.compactMap { attrs[$0] }
    return candidates.lazy.compactMap { safeURL($0, baseURL: baseURL, schemes: imageSchemes) }.first
  }

  static let trackerHosts = [
    "doubleclick.net", "google-analytics.com", "pixel.wp.com", "stats.wordpress.com",
    "pixel.quantserve.com", "feeds.feedblitz.com", "pixel.mathtag.com",
  ]

  static func safeURL(_ raw: String, baseURL: URL?, schemes: Set<String>) -> URL? {
    // WHATWG URL parsing: trim leading/trailing C0 controls and spaces, remove tab/LF/CR anywhere
    // (`java\tscript:`). Other internal characters (spaces) are kept and percent-encoded.
    var scalars = Substring(raw).unicodeScalars.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }[...]
    while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
    while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
    let cleaned = String(String.UnicodeScalarView(scalars)).replacingOccurrences(of: " ", with: "%20")
    guard !cleaned.isEmpty, let url = URL(string: cleaned, relativeTo: baseURL)?.absoluteURL,
      let scheme = url.scheme?.lowercased(), schemes.contains(scheme),
      !imageSchemes.contains(scheme) || ReaderWebLink.isWebURL(url)  // http(s) must have a host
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
}
