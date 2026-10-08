#if canImport(Network)
import Foundation
import Network

/// Network reachability as an `AsyncStream<Bool>` (true = path satisfied). Apple platforms only.
public enum NetworkReachability {
  public static func updates() -> AsyncStream<Bool> {
    AsyncStream { continuation in
      let monitor = NWPathMonitor()
      monitor.pathUpdateHandler = { path in
        continuation.yield(path.status == .satisfied)
      }
      continuation.onTermination = { _ in
        monitor.cancel()
      }
      monitor.start(queue: DispatchQueue(label: "studios.aureum.pulse.network-reachability"))
    }
  }
}
#endif
