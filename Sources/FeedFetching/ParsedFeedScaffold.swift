import Foundation

/// Minimal parsed-feed scaffold (normalization lands in AUR-17).
public struct ParsedFeedScaffold: Sendable, Equatable {
  public enum Format: String, Sendable, Equatable {
    case rss
    case atom
    case rdf
    case json
  }

  public let format: Format
  public let title: String?

  public init(format: Format, title: String?) {
    self.format = format
    self.title = title
  }
}
