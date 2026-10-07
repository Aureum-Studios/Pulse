import Foundation

/// Typed transport / parse failures for feed fetching.
public enum FeedFetchError: Error, Sendable, Equatable {
  case dns(String?)
  case tls(String?)
  case timeout
  case httpStatus(Int)
  case parse(String?)

  /// Maps URLSession / transport errors onto typed cases.
  ///
  /// URLError mapping choices:
  /// - **dns**: `.cannotFindHost`, `.dnsLookupFailed`, `.cannotConnectToHost`
  ///   (host resolution or establishing a TCP connection to the named host failed).
  /// - **tls**: `.serverCertificateUntrusted`, `.serverCertificateHasBadDate`,
  ///   `.serverCertificateHasUnknownRoot`, `.serverCertificateNotYetValid`,
  ///   `.clientCertificateRejected`, `.clientCertificateRequired`,
  ///   `.secureConnectionFailed`.
  /// - **timeout**: `.timedOut`.
  /// - Unmapped `URLError` / other errors fall back to `.dns` with a description
  ///   so callers always see a typed `FeedFetchError` from the client seam.
  public static func mapTransportError(_ error: Error) -> FeedFetchError {
    if let already = error as? FeedFetchError {
      return already
    }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
        return .dns(urlError.localizedDescription)
      case .serverCertificateUntrusted,
        .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot,
        .serverCertificateNotYetValid,
        .clientCertificateRejected,
        .clientCertificateRequired,
        .secureConnectionFailed:
        return .tls(urlError.localizedDescription)
      case .timedOut:
        return .timeout
      default:
        return .dns(urlError.localizedDescription)
      }
    }
    return .dns(error.localizedDescription)
  }
}
