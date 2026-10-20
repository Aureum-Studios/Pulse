import Foundation
import Observation

/// Result of opening the on-device library at launch (AUR-72). There is no in-memory fallback:
/// if the store can't be opened the app shows ``LibraryLoadErrorView`` instead of running on a
/// temporary store whose changes would silently be lost.
public enum LibraryLoadState<Session> {
  /// The store opened; `Session` is whatever the app builds on it.
  case loaded(Session)
  case failed(any Error)
}

/// Opens the library once at launch and again only when the user taps Try Again on the error
/// screen, which is the only way to recover: the app never asks the user to quit or relaunch.
/// Every failed attempt leaves the screen retryable.
@MainActor
@Observable
public final class LibraryLoader<Session> {
  public private(set) var state: LibraryLoadState<Session>
  @ObservationIgnored private let load: @MainActor () throws -> Session
  @ObservationIgnored private var isAttempting = false

  public init(load: @escaping @MainActor () throws -> Session) {
    self.load = load
    isAttempting = true
    state = Self.attempt(load)
    isAttempting = false
  }

  /// The loaded session, or `nil` while the error screen is showing.
  public var session: Session? {
    if case .loaded(let session) = state { return session }
    return nil
  }

  /// Re-attempts loading after a failure. Does nothing once loaded, or while an attempt is
  /// still running (a second tap never starts a nested attempt).
  public func retry() {
    guard case .failed = state, !isAttempting else { return }
    isAttempting = true
    defer { isAttempting = false }
    state = Self.attempt(load)
  }

  private static func attempt(_ load: @MainActor () throws -> Session) -> LibraryLoadState<Session> {
    do {
      return .loaded(try load())
    } catch {
      return .failed(error)
    }
  }
}
