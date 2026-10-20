import Foundation
import Observation

/// Result of opening the on-device library at launch (AUR-72). There is no in-memory fallback:
/// if the store can't be opened the app shows ``LibraryLoadErrorView`` instead of running on a
/// temporary store whose changes would silently be lost.
public enum LibraryLoadState<Library> {
  case loaded(Library)
  case failed(any Error)
}

/// Opens the library once at launch and again only when the user taps Retry on the error screen.
/// `load` receives `isRetry` so the app can skip work that is only valid during launch (iOS
/// registers its background-refresh handler then).
@MainActor
@Observable
public final class LibraryLoader<Library> {
  public private(set) var state: LibraryLoadState<Library>
  @ObservationIgnored private let load: @MainActor (_ isRetry: Bool) throws -> Library

  public init(load: @escaping @MainActor (_ isRetry: Bool) throws -> Library) {
    self.load = load
    state = Self.attempt(load, isRetry: false)
  }

  /// The loaded library, or `nil` while the error screen is showing.
  public var library: Library? {
    if case .loaded(let library) = state { return library }
    return nil
  }

  /// Re-attempts loading after a failure. Does nothing once loaded.
  public func retry() {
    guard case .failed = state else { return }
    state = Self.attempt(load, isRetry: true)
  }

  private static func attempt(
    _ load: @MainActor (_ isRetry: Bool) throws -> Library, isRetry: Bool
  ) -> LibraryLoadState<Library> {
    do {
      return .loaded(try load(isRetry))
    } catch {
      return .failed(error)
    }
  }
}

/// Error-screen copy. `NSLocalizedString` against `Bundle.main` (as `OnboardingCopy`), so the
/// app's string catalog owns translations and it still builds on Linux.
public enum LibraryLoadErrorCopy {
  public static var title: String {
    NSLocalizedString(
      "libraryLoad.error.title", value: "Couldn’t Load Your Data",
      comment: "Error screen title: the on-device library couldn't be opened")
  }

  public static var message: String {
    NSLocalizedString(
      "libraryLoad.error.message",
      value: "Pulse couldn’t open your library. Please quit and relaunch Pulse. Your saved data hasn’t been changed.",
      comment: "Error screen body: asks the user to relaunch the app")
  }

  public static var retry: String {
    NSLocalizedString("libraryLoad.error.retry", value: "Try Again", comment: "Error screen button: retry opening the library")
  }
}
