import Foundation

/// Outcome of a feed HTTP fetch, including redirect and cache-validator metadata.
///
/// `Equatable` is omitted because `HTTPURLResponse` is not `Equatable`;
/// `Body` and `CacheValidators` remain equatable for tests.
public struct FeedFetchResult: Sendable {
  public enum Body: Sendable, Equatable {
    case notModified
    case bytes(Data)
  }

  public let body: Body
  public let response: HTTPURLResponse
  /// URL originally requested by the caller.
  public let requestURL: URL
  /// URL of the final (non-redirect) response after following the chain.
  public let finalURL: URL
  /// Non-nil iff a 301 or 308 was seen; absolute Location of the last permanent hop.
  public let permanentURL: URL?
  public let validators: CacheValidators

  public init(
    body: Body,
    response: HTTPURLResponse,
    requestURL: URL,
    finalURL: URL,
    permanentURL: URL?,
    validators: CacheValidators
  ) {
    self.body = body
    self.response = response
    self.requestURL = requestURL
    self.finalURL = finalURL
    self.permanentURL = permanentURL
    self.validators = validators
  }
}
