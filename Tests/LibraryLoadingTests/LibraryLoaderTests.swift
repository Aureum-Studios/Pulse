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

  /// Repeated taps that keep failing always leave the error screen retryable, and the next
  /// successful attempt loads.
  @Test func repeatedFailedRetriesStayRetryableUntilOneSucceeds() {
    let store = FakeStore(failing: [1, 2, 3, 4, 5])
    let loader = LibraryLoader(load: store.open)

    for expectedAttempt in 2...5 {
      loader.retry()
      guard case .failed(let error) = loader.state else {
        Issue.record("expected .failed after attempt \(expectedAttempt), got \(loader.state)")
        return
      }
      #expect((error as? StoreOpenFailed)?.attempt == expectedAttempt)
    }
    loader.retry()

    #expect(loader.session == "session #6")
    #expect(store.attempts == 6)
  }

  /// A tap that arrives while an attempt is still running is ignored rather than starting a
  /// second, nested attempt; the screen stays retryable afterwards.
  @Test func retryDuringAnInFlightAttemptIsIgnored() {
    final class Box { var loader: LibraryLoader<String>? }
    let box = Box()
    var attempts = 0
    let loader = LibraryLoader<String> {
      attempts += 1
      if attempts == 2 { box.loader?.retry() }  // tap while attempt 2 is in flight
      if attempts <= 2 { throw StoreOpenFailed(attempt: attempts) }
      return "session #\(attempts)"
    }
    box.loader = loader

    loader.retry()
    #expect(attempts == 2)
    guard case .failed(let error) = loader.state else {
      Issue.record("expected .failed, got \(loader.state)")
      return
    }
    #expect((error as? StoreOpenFailed)?.attempt == 2)

    loader.retry()
    #expect(loader.session == "session #3")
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
  @Test func saysTheDataCouldNotBeLoadedAndOffersOnlyTryAgain() {
    #expect(LibraryLoadErrorCopy.title == "Couldn’t Load Your Data")
    #expect(LibraryLoadErrorCopy.message == "Pulse couldn’t open your library. Your saved data hasn’t been changed.")
    #expect(LibraryLoadErrorCopy.retry == "Try Again")
  }

  /// Osniel: never ask the user to kill the app; Try Again is the only way to recover.
  @Test(arguments: [LibraryLoadErrorCopy.title, LibraryLoadErrorCopy.message, LibraryLoadErrorCopy.retry])
  func neverTellsTheUserToRestartTheApp(_ text: String) {
    for word in ["relaunch", "quit", "restart", "reopen", "close"] {
      #expect(!text.localizedCaseInsensitiveContains(word), "\(word) in \(text)")
    }
  }
}
