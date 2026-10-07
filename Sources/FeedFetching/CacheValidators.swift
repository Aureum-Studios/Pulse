import Foundation

/// HTTP cache validators for conditional GET (ETag / Last-Modified).
public struct CacheValidators: Sendable, Equatable {
  public var etag: String?
  public var lastModified: String?

  public init(etag: String? = nil, lastModified: String? = nil) {
    self.etag = etag
    self.lastModified = lastModified
  }

  /// Reads `ETag` / `Last-Modified` from a response.
  public static func extracting(from response: HTTPURLResponse) -> CacheValidators {
    CacheValidators(
      etag: response.value(forHTTPHeaderField: "ETag"),
      lastModified: response.value(forHTTPHeaderField: "Last-Modified")
    )
  }

  /// Prefers non-nil values from `other` (typically the response), falling back to `self`.
  public func mergingPreferring(_ other: CacheValidators) -> CacheValidators {
    CacheValidators(
      etag: other.etag ?? etag,
      lastModified: other.lastModified ?? lastModified
    )
  }

  /// Applies conditional request headers when values are present.
  public func apply(to request: inout URLRequest) {
    if let etag {
      request.setValue(etag, forHTTPHeaderField: "If-None-Match")
    }
    if let lastModified {
      request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
    }
  }
}
