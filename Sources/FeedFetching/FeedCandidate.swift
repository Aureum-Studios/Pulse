import Foundation

/// A discovered feed alternate from an HTML page (`<link rel="alternate" …>`).
public struct FeedCandidate: Sendable, Equatable {
  public let url: URL
  public let title: String?
  public let mimeType: String?

  public init(url: URL, title: String?, mimeType: String?) {
    self.url = url
    self.title = title
    self.mimeType = mimeType
  }
}
