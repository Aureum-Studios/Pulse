import Foundation

/// Production `HTTPTransport` backed by `URLSession` with Pulse timeout defaults.
///
/// Redirect following is owned by `FeedFetchingClient`, so the default session
/// refuses URLSession auto-follow via a task delegate.
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
  /// Module-internal so tests can assert configuration via `@testable import`; not part of the public surface.
  let session: URLSession
  /// Retained for the session lifetime when we own the session.
  private let redirectDelegate: RedirectRefusingDelegate?

  public init(session: URLSession? = nil) {
    if let session {
      self.redirectDelegate = nil
      self.session = session
    } else {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.timeoutIntervalForRequest = HTTPDefaults.requestTimeout
      configuration.timeoutIntervalForResource = HTTPDefaults.requestTimeout
      let delegate = RedirectRefusingDelegate()
      self.redirectDelegate = delegate
      self.session = URLSession(
        configuration: configuration,
        delegate: delegate,
        delegateQueue: nil
      )
    }
  }

  public func data(for request: URLRequest) async throws -> HTTPTransportResponse {
    let (data, response) = try await session.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    return HTTPTransportResponse(data: data, response: httpResponse)
  }
}

/// Returns `nil` from the redirection completion handler so URLSession surfaces
/// the 3xx response to the caller instead of following it.
private final class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
