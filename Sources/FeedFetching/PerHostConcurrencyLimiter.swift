import Foundation

/// Bounds concurrent async work per URL host for polite refresh (stories 98/99).
public actor PerHostConcurrencyLimiter {
  private let maxConcurrentPerHost: Int
  private var activeCounts: [String: Int] = [:]
  private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

  public init(maxConcurrentPerHost: Int = 2) {
    self.maxConcurrentPerHost = max(1, maxConcurrentPerHost)
  }

  /// Runs `operation` while holding a per-host permit. Different hosts are independent.
  public func withPermit<T: Sendable>(
    for url: URL,
    operation: @Sendable () async throws -> T
  ) async rethrows -> T {
    let host = Self.hostKey(for: url)
    await acquire(host)
    do {
      let value = try await operation()
      release(host)
      return value
    } catch {
      release(host)
      throw error
    }
  }

  private static func hostKey(for url: URL) -> String {
    url.host?.lowercased() ?? ""
  }

  private func acquire(_ host: String) async {
    if activeCounts[host, default: 0] < maxConcurrentPerHost {
      activeCounts[host, default: 0] += 1
      return
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      waiters[host, default: []].append(continuation)
    }
    // Permit transferred from the releaser; active count already accounts for us.
  }

  private func release(_ host: String) {
    if var hostWaiters = waiters[host], !hostWaiters.isEmpty {
      let next = hostWaiters.removeFirst()
      waiters[host] = hostWaiters.isEmpty ? nil : hostWaiters
      next.resume()
    } else {
      let nextCount = activeCounts[host, default: 0] - 1
      if nextCount <= 0 {
        activeCounts.removeValue(forKey: host)
      } else {
        activeCounts[host] = nextCount
      }
    }
  }
}
