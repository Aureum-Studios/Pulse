import FeedHealth

extension FeedFailureClass {
  /// Classifies a fetch failure for FeedHealth. Exhaustive on purpose (no `default`): a new
  /// `FeedFetchError` case must be classified here before FeedFetching compiles.
  public init(_ error: FeedFetchError) {
    switch error {
    case .dns: self = .dns
    case .tls: self = .tls
    case .timeout: self = .timeout
    case .httpStatus(let status): self = .httpStatus(status)
    case .parse: self = .parse
    case .other: self = .other
    }
  }
}
