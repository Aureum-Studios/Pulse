import Testing
@testable import LibraryLoading

private struct StoreOpenFailed: Error {}

/// Records each load attempt and fails the ones listed in `failing` (1-based attempt numbers).
@MainActor
private final class FakeStore {
  private(set) var attempts: [Bool] = []  // isRetry per attempt
  var failing: Set<Int>

  init(failing: Set<Int> = []) { self.failing = failing }

  func open(isRetry: Bool) throws -> String {
    attempts.append(isRetry)
    if failing.contains(attempts.count) { throw StoreOpenFailed() }
    return "library #\(attempts.count)"
  }
}

@MainActor
struct LibraryLoaderTests {
  @Test func storeOpenFailureYieldsTheErrorStateAndNoFallback() {
    let store = FakeStore(failing: [1])
    let loader = LibraryLoader(load: store.open(isRetry:))

    guard case .failed(let error) = loader.state else {
      Issue.record("expected .failed, got \(loader.state)")
      return
    }
    #expect(error is StoreOpenFailed)
    #expect(loader.library == nil)
    // One attempt, no second "fallback" attempt behind the user's back.
    #expect(store.attempts == [false])
  }

  @Test func storeOpenSuccessYieldsTheLoadedLibrary() {
    let store = FakeStore()
    let loader = LibraryLoader(load: store.open(isRetry:))

    #expect(loader.library == "library #1")
    #expect(store.attempts == [false])
  }

  @Test func retryReattemptsLoadingAfterAFailure() {
    let store = FakeStore(failing: [1])
    let loader = LibraryLoader(load: store.open(isRetry:))

    loader.retry()

    #expect(loader.library == "library #2")
    #expect(store.attempts == [false, true])
  }

  @Test func retryThatFailsAgainStaysOnTheErrorState() {
    let store = FakeStore(failing: [1, 2])
    let loader = LibraryLoader(load: store.open(isRetry:))

    loader.retry()

    guard case .failed = loader.state else {
      Issue.record("expected .failed, got \(loader.state)")
      return
    }
    #expect(store.attempts == [false, true])
  }

  @Test func retryDoesNothingOnceLoaded() {
    let store = FakeStore()
    let loader = LibraryLoader(load: store.open(isRetry:))

    loader.retry()

    #expect(loader.library == "library #1")
    #expect(store.attempts == [false])
  }
}

struct LibraryLoadErrorCopyTests {
  @Test func saysTheDataCouldNotBeLoadedAndAsksToRelaunch() {
    #expect(LibraryLoadErrorCopy.title == "Couldn’t Load Your Data")
    #expect(LibraryLoadErrorCopy.message.contains("couldn’t open your library"))
    #expect(LibraryLoadErrorCopy.message.contains("relaunch Pulse"))
    #expect(LibraryLoadErrorCopy.retry == "Try Again")
  }
}
