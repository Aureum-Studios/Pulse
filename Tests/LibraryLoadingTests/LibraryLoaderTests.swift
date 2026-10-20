import Testing
@testable import LibraryLoading

private struct StoreOpenFailed: Error {
  let attempt: Int
}

/// Counts load attempts and fails the ones listed in `failing` (1-based attempt numbers).
@MainActor
private final class FakeStore {
  private(set) var attempts = 0
  var failing: Set<Int>

  init(failing: Set<Int> = []) { self.failing = failing }

  func open() throws -> String {
    attempts += 1
    if failing.contains(attempts) { throw StoreOpenFailed(attempt: attempts) }
    return "session #\(attempts)"
  }
}

@MainActor
struct LibraryLoaderTests {
  @Test func storeOpenFailureYieldsTheErrorStateAndNoFallback() {
    let store = FakeStore(failing: [1])
    let loader = LibraryLoader(load: store.open)

    guard case .failed(let error) = loader.state else {
      Issue.record("expected .failed, got \(loader.state)")
      return
    }
    #expect((error as? StoreOpenFailed)?.attempt == 1)
    #expect(loader.session == nil)
    // One attempt, no second "fallback" attempt behind the user's back.
    #expect(store.attempts == 1)
  }

  @Test func storeOpenSuccessYieldsTheLoadedSession() {
    let store = FakeStore()
    let loader = LibraryLoader(load: store.open)

    #expect(loader.session == "session #1")
    #expect(store.attempts == 1)
  }

  @Test func retryReattemptsLoadingAfterAFailure() {
    let store = FakeStore(failing: [1])
    let loader = LibraryLoader(load: store.open)

    loader.retry()

    #expect(loader.session == "session #2")
    #expect(store.attempts == 2)
  }

  @Test func retryThatFailsAgainStaysOnTheErrorStateWithTheNewError() {
    let store = FakeStore(failing: [1, 2])
    let loader = LibraryLoader(load: store.open)

    loader.retry()

    guard case .failed(let error) = loader.state else {
      Issue.record("expected .failed, got \(loader.state)")
      return
    }
    #expect((error as? StoreOpenFailed)?.attempt == 2)
    #expect(store.attempts == 2)
  }

  @Test func retryDoesNothingOnceLoaded() {
    let store = FakeStore()
    let loader = LibraryLoader(load: store.open)

    loader.retry()

    #expect(loader.session == "session #1")
    #expect(store.attempts == 1)
  }
}

struct LibraryLoadErrorCopyTests {
  @Test func saysTheDataCouldNotBeLoadedAndAsksToRelaunch() {
    #expect(LibraryLoadErrorCopy.title == "Couldn’t Load Your Data")
    #expect(LibraryLoadErrorCopy.message.contains("couldn’t open your library"))
    #expect(LibraryLoadErrorCopy.message.contains("relaunch Pulse"))
    #expect(LibraryLoadErrorCopy.message.contains("Your saved data hasn’t been changed"))
    #expect(LibraryLoadErrorCopy.retry == "Try Again")
  }
}
