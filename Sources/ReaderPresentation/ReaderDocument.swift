import Foundation

/// Builds the full HTML document loaded into the reader web view.
public enum ReaderDocument {
  /// Scripts are disallowed by CSP as defence in depth (the web view also disables JavaScript).
  public static let contentSecurityPolicy =
    "default-src 'none'; img-src https: http: data:; media-src https: http:; style-src 'unsafe-inline'; script-src 'none'; form-action 'none'; base-uri 'none'; frame-src 'none'"

  /// - Parameter body: Already-sanitized HTML (see ``HTMLSanitizer``).
  public static func html(body: String, baseURL: URL?, direction: TextDirection, stylesheet: ReaderStylesheet) -> String {
    let base = baseURL.map { "<base href=\"\(HTMLSanitizer.escapeAttribute($0.absoluteString))\">" } ?? ""
    return """
      <!DOCTYPE html>
      <html dir="\(direction.rawValue)">
      <head>
      <meta charset="utf-8">
      <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      \(base)
      <style>\(stylesheet.css)</style>
      </head>
      <body>\(body)</body>
      </html>
      """
  }
}
