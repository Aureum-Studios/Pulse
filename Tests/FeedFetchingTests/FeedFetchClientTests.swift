import Foundation
import Testing
@testable import FeedFetching

struct FeedFetchClientTests {
  @Test
  func conditionalGETSendsValidators() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(
        url: url,
        status: 200,
        headers: [
          "ETag": "\"abc\"",
          "Last-Modified": "Wed, 07 Oct 2026 15:00:00 GMT",
        ],
        body: Data("<rss/>".utf8)
      )
    )
    let client = FeedFetchingClient(transport: fake)
    let validators = CacheValidators(etag: "\"abc\"", lastModified: "Wed, 07 Oct 2026 12:00:00 GMT")

    _ = try await client.fetch(url: url, validators: validators)

    #expect(fake.lastRequest?.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
    #expect(
      fake.lastRequest?.value(forHTTPHeaderField: "If-Modified-Since")
        == "Wed, 07 Oct 2026 12:00:00 GMT"
    )
    #expect(fake.lastRequest?.value(forHTTPHeaderField: "User-Agent") == HTTPDefaults.userAgent)
  }

  @Test
  func status304ReturnsNotModified() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(
        url: url,
        status: 304,
        headers: [
          "ETag": "\"fresh\"",
          "Last-Modified": "Wed, 07 Oct 2026 15:00:00 GMT",
        ]
      )
    )
    let client = FeedFetchingClient(transport: fake)
    let prior = CacheValidators(etag: "\"stale\"", lastModified: "Mon, 05 Oct 2026 00:00:00 GMT")

    let result = try await client.fetch(url: url, validators: prior)

    #expect(result.body == .notModified)
    #expect(result.validators.etag == "\"fresh\"")
    #expect(result.validators.lastModified == "Wed, 07 Oct 2026 15:00:00 GMT")
    #expect(result.finalURL == url)
  }

  @Test
  func status304KeepsPriorValidatorsWhenResponseOmitsThem() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(url: url, status: 304)
    )
    let client = FeedFetchingClient(transport: fake)
    let prior = CacheValidators(etag: "\"keep\"", lastModified: "Tue, 06 Oct 2026 00:00:00 GMT")

    let result = try await client.fetch(url: url, validators: prior)

    #expect(result.body == .notModified)
    #expect(result.validators.etag == "\"keep\"")
    #expect(result.validators.lastModified == "Tue, 06 Oct 2026 00:00:00 GMT")
  }

  @Test
  func redirect301Then200SetsPermanentURL() async throws {
    let original = URL(string: "https://example.com/old.xml")!
    let permanent = URL(string: "https://cdn.example.com/new.xml")!
    let body = Data("feed-bytes".utf8)
    let fake = FakeHTTPTransport(
      handler: { request in
        if request.url == original {
          return FakeHTTPHelpers.response(
            url: original,
            status: 301,
            headers: ["Location": "https://cdn.example.com/new.xml"]
          )
        }
        #expect(request.url == permanent)
        return FakeHTTPHelpers.response(
          url: permanent,
          status: 200,
          headers: ["ETag": "\"v1\""],
          body: body
        )
      }
    )
    let client = FeedFetchingClient(transport: fake)

    let result = try await client.fetch(url: original, validators: nil)

    #expect(result.body == .bytes(body))
    #expect(result.requestURL == original)
    #expect(result.finalURL == permanent)
    #expect(result.permanentURL == permanent)
    #expect(result.validators.etag == "\"v1\"")
    #expect(fake.requests.count == 2)
  }

  @Test
  func redirect302Then200LeavesPermanentURLNil() async throws {
    let original = URL(string: "https://example.com/feed.xml")!
    let temporary = URL(string: "https://example.com/tmp.xml")!
    let body = Data("ok".utf8)
    let fake = FakeHTTPTransport(
      responses: [
        FakeHTTPHelpers.response(
          url: original,
          status: 302,
          headers: ["Location": "/tmp.xml"]
        ),
        FakeHTTPHelpers.response(url: temporary, status: 200, body: body),
      ]
    )
    let client = FeedFetchingClient(transport: fake)

    let result = try await client.fetch(url: original, validators: nil)

    #expect(result.body == .bytes(body))
    #expect(result.finalURL == temporary)
    #expect(result.permanentURL == nil)
  }

  @Test
  func redirect308Then200SetsPermanentURL() async throws {
    let original = URL(string: "https://example.com/a.xml")!
    let permanent = URL(string: "https://example.com/b.xml")!
    let fake = FakeHTTPTransport(
      responses: [
        FakeHTTPHelpers.response(
          url: original,
          status: 308,
          headers: ["Location": "https://example.com/b.xml"]
        ),
        FakeHTTPHelpers.response(url: permanent, status: 200, body: Data("x".utf8)),
      ]
    )
    let client = FeedFetchingClient(transport: fake)

    let result = try await client.fetch(url: original, validators: nil)

    #expect(result.permanentURL == permanent)
    #expect(result.finalURL == permanent)
  }

  @Test
  func redirectMissingLocationThrowsHTTPStatus() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(url: url, status: 301)
    )
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected httpStatus throw")
    } catch let error as FeedFetchError {
      #expect(error == .httpStatus(301))
    }
  }

  /// AUR-70: a feed server can't bounce the client to a local file or another non-web scheme.
  @Test
  func redirectToNonWebSchemeThrowsWithoutFollowing() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    for location in ["file:///etc/passwd", "ftp://example.com/feed.xml", "data:text/xml,<rss/>"] {
      let fake = FakeHTTPTransport(
        response: FakeHTTPHelpers.response(url: url, status: 302, headers: ["Location": location])
      )
      let client = FeedFetchingClient(transport: fake)
      do {
        _ = try await client.fetch(url: url, validators: nil)
        Issue.record("expected httpStatus throw for \(location)")
      } catch let error as FeedFetchError {
        #expect(error == .httpStatus(302))
      }
      #expect(fake.requests.count == 1)
    }
  }

  /// AUR-70 r1 (O2): the first hop is held to the same http(s) rule as redirects.
  @Test
  func nonWebURLThrowsWithoutARequest() async throws {
    for raw in ["file:///etc/passwd", "ftp://example.com/feed.xml", "https:///feed.xml"] {
      let url = try #require(URL(string: raw))
      let fake = FakeHTTPTransport(response: FakeHTTPHelpers.response(url: url, status: 200))
      let client = FeedFetchingClient(transport: fake)
      await #expect(throws: FeedFetchError.other("Unsupported URL")) {
        _ = try await client.fetch(url: url, validators: nil)
      }
      #expect(fake.requests.isEmpty)
    }
  }

  /// AUR-70 r1 (O3): no https → http downgrade, no credentials in a redirect target.
  @Test
  func redirectDowngradeOrCredentialsThrowWithoutFollowing() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    for location in [
      "http://example.com/feed.xml", "HTTP://example.com/feed.xml", "https://user:secret@example.com/feed.xml",
      "https://user@example.com/feed.xml",
    ] {
      let fake = FakeHTTPTransport(
        response: FakeHTTPHelpers.response(url: url, status: 301, headers: ["Location": location])
      )
      let client = FeedFetchingClient(transport: fake)
      await #expect(throws: FeedFetchError.httpStatus(301)) {
        _ = try await client.fetch(url: url, validators: nil)
      }
      #expect(fake.requests.count == 1)
    }
  }

  @Test
  func http500ThrowsHTTPStatus() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(
      response: FakeHTTPHelpers.response(url: url, status: 500)
    )
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected httpStatus throw")
    } catch let error as FeedFetchError {
      #expect(error == .httpStatus(500))
    }
  }

  @Test
  func timedOutMapsToTimeout() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.timedOut))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected timeout")
    } catch let error as FeedFetchError {
      #expect(error == .timeout)
    }
  }

  @Test
  func dnsURLErrorMapsToDNS() async throws {
    let url = URL(string: "https://missing.example/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.cannotFindHost))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected dns")
    } catch let error as FeedFetchError {
      guard case .dns = error else {
        Issue.record("expected .dns, got \(error)")
        return
      }
    }
  }

  @Test
  func tlsURLErrorMapsToTLS() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.serverCertificateUntrusted))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected tls")
    } catch let error as FeedFetchError {
      guard case .tls = error else {
        Issue.record("expected .tls, got \(error)")
        return
      }
    }
  }

  @Test
  func cancellationErrorPropagatesAsCancellation() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(CancellationError())])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected CancellationError")
    } catch is CancellationError {
      // Cancelled refresh must stop — not look like DNS and get retried.
    } catch let error as FeedFetchError {
      Issue.record("expected CancellationError, got FeedFetchError.\(error)")
    } catch {
      Issue.record("expected CancellationError, got \(error)")
    }
  }

  @Test
  func urlErrorCancelledPropagatesAsCancellation() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.cancelled))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected CancellationError")
    } catch is CancellationError {
      // expected
    } catch let error as FeedFetchError {
      Issue.record("expected CancellationError, got FeedFetchError.\(error)")
    } catch {
      Issue.record("expected CancellationError, got \(error)")
    }
  }

  @Test
  func notConnectedToInternetMapsToOther() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.notConnectedToInternet))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected other")
    } catch let error as FeedFetchError {
      guard case .other = error else {
        Issue.record("expected .other, got \(error)")
        return
      }
    } catch {
      Issue.record("expected FeedFetchError.other, got \(error)")
    }
  }

  @Test
  func networkConnectionLostMapsToOther() async throws {
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(URLError(.networkConnectionLost))])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected other")
    } catch let error as FeedFetchError {
      guard case .other = error else {
        Issue.record("expected .other, got \(error)")
        return
      }
    } catch {
      Issue.record("expected FeedFetchError.other, got \(error)")
    }
  }

  @Test
  func unmappedArbitraryErrorMapsToOther() async throws {
    struct WeirdTransportError: Error {}
    let url = URL(string: "https://example.com/feed.xml")!
    let fake = FakeHTTPTransport(results: [.failure(WeirdTransportError())])
    let client = FeedFetchingClient(transport: fake)

    do {
      _ = try await client.fetch(url: url, validators: nil)
      Issue.record("expected other")
    } catch let error as FeedFetchError {
      guard case .other = error else {
        Issue.record("expected .other, got \(error)")
        return
      }
    } catch {
      Issue.record("expected FeedFetchError.other, got \(error)")
    }
  }

  @Test
  func mapTransportErrorCancellationDoesNotBecomeDNS() throws {
    do {
      _ = try FeedFetchError.mapTransportError(CancellationError())
      Issue.record("expected CancellationError throw")
    } catch is CancellationError {
      // expected
    }

    do {
      _ = try FeedFetchError.mapTransportError(URLError(.cancelled))
      Issue.record("expected CancellationError throw")
    } catch is CancellationError {
      // expected
    }
  }

  @Test
  func parseFeedBadDataThrowsParse() {
    let client = FeedFetchingClient(transport: UnusedTransport())
    do {
      _ = try client.parseFeed(data: Data("not a feed".utf8), sourceFeedURL: URL(string: "https://example.com/feed.xml")!)
      Issue.record("expected parse error")
    } catch let error as FeedFetchError {
      guard case .parse = error else {
        Issue.record("expected .parse, got \(error)")
        return
      }
    } catch {
      Issue.record("expected FeedFetchError.parse, got \(error)")
    }
  }
}

