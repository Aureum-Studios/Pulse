import Foundation

/// Typed transport / parse failures for feed fetching.
public enum FeedFetchError: Error, Sendable, Equatable {
  case dns(String?)
  case tls(String?)
  case timeout
  case httpStatus(Int)
  case parse(String?)
  /// Residual transport / offline / unmapped failures (not DNS-shaped).
  case other(String?)

  /// Maps URLSession / transport errors onto typed cases.
  ///
  /// Propagates cancellation: `CancellationError` and `URLError.cancelled` are
  /// rethrown as `CancellationError` so a cancelled refresh stops instead of
  /// looking like a DNS failure that gets retried.
  ///
  /// URLError mapping choices:
  /// - **dns**: `.cannotFindHost`, `.dnsLookupFailed`, and `.cannotConnectToHost`.
  ///   `.cannotConnectToHost` is kept under dns (not residual) because at this
  ///   seam it usually means the named host could not be reached after lookup /
  ///   connection setup failed in a host-identity way; callers that retry DNS
  ///   failures would also want to back off on this. True offline /
  ///   connectivity-lost codes go to **other**.
  /// - **tls**: `.serverCertificateUntrusted`, `.serverCertificateHasBadDate`,
  ///   `.serverCertificateHasUnknownRoot`, `.serverCertificateNotYetValid`,
  ///   `.clientCertificateRejected`, `.clientCertificateRequired`,
  ///   `.secureConnectionFailed`.
  /// - **timeout**: `.timedOut`.
  /// - **other**: offline / residual codes (e.g. `.notConnectedToInternet`,
  ///   `.networkConnectionLost`, `.badURL`) and any non-URLError `Error`.
  public static func mapTransportError(_ error: Error) throws -> FeedFetchError {
    if let already = error as? FeedFetchError {
      return already
    }
    if error is CancellationError {
      throw CancellationError()
    }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .cancelled:
        throw CancellationError()
      case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
        // See dns rationale above for `.cannotConnectToHost`.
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
      case .notConnectedToInternet, .networkConnectionLost, .badURL:
        return .other(urlError.localizedDescription)
      default:
        return .other(urlError.localizedDescription)
      }
    }
    return .other(error.localizedDescription)
  }
}
