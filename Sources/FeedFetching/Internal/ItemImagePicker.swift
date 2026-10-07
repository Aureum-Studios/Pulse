import Foundation

enum ItemImagePicker {
  static func pick(
    enclosureURL: String?,
    enclosureMIME: String?,
    mediaThumbnailURLs: [String],
    mediaContentImageURLs: [String],
    jsonImage: String?,
    jsonBannerImage: String?,
    contentHTML: String?,
    summary: String?,
    baseURL: URL
  ) -> URL? {
    if let mime = enclosureMIME, mime.lowercased().hasPrefix("image/"),
       let url = URLResolution.resolve(enclosureURL, against: baseURL) {
      return url
    }

    for candidate in mediaThumbnailURLs {
      if let url = URLResolution.resolve(candidate, against: baseURL) {
        return url
      }
    }

    for candidate in mediaContentImageURLs {
      if let url = URLResolution.resolve(candidate, against: baseURL) {
        return url
      }
    }

    if let url = URLResolution.resolve(jsonImage, against: baseURL) {
      return url
    }
    if let url = URLResolution.resolve(jsonBannerImage, against: baseURL) {
      return url
    }

    if let src = firstImageSrc(in: contentHTML) ?? firstImageSrc(in: summary) {
      return URLResolution.resolve(src, against: baseURL)
    }

    return nil
  }

  static func firstImageSrc(in html: String?) -> String? {
    guard let html, !html.isEmpty else { return nil }
    // Simple case-insensitive <img ... src="..."> / src='...'
    guard let imgRange = html.range(of: "<img", options: [.caseInsensitive]) else {
      return nil
    }
    let fromImg = html[imgRange.lowerBound...]
    guard let tagEnd = fromImg.firstIndex(of: ">") else { return nil }
    let tag = fromImg[..<tagEnd]

    if let src = attributeValue(named: "src", in: tag) {
      return src
    }
    return nil
  }

  private static func attributeValue(named name: String, in tag: Substring) -> String? {
    let patterns = [
      "\(name)=\"([^\"]+)\"",
      "\(name)='([^']+)'",
    ]
    for pattern in patterns {
      guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
        continue
      }
      let ns = NSRange(tag.startIndex..<tag.endIndex, in: tag)
      if let match = regex.firstMatch(in: String(tag), options: [], range: ns),
         match.numberOfRanges > 1,
         let range = Range(match.range(at: 1), in: tag) {
        return String(tag[range])
      }
    }
    return nil
  }
}
