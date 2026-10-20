import Foundation

/// Renders ``ReaderHeader`` as the HTML shown above the article body. All fields are escaped text;
/// an all-blank header renders nothing.
public enum ReaderHeaderRenderer {
  public static func html(_ header: ReaderHeader) -> String {
    let meta = [header.author, header.source, header.publishDate].compactMap { $0.map(HTMLSanitizer.escapeText) }
    guard header.title != nil || !meta.isEmpty else { return "" }
    var out = "<header class=\"reader-header\">"
    if let title = header.title { out += "<h1 class=\"reader-title\">\(HTMLSanitizer.escapeText(title))</h1>" }
    if !meta.isEmpty { out += "<p class=\"reader-meta\">\(meta.joined(separator: " · "))</p>" }
    return out + "</header>"
  }
}
