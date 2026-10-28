#if DEBUG
  import Foundation
  import Onboarding
  import StarterCatalog

  /// Offline onboarding loads for UI tests and QA (`-PulseOnboardingStub succeed|fail`): subscribe
  /// and OPML import never touch the network or the library, and the OPML picker returns a canned
  /// file. Debug builds only.
  ///
  /// By default each stubbed load finishes after `autoReleaseDelay`, as before AUR-82, so a manual
  /// launch reaches the finished and all-failed screens on its own. With `-PulseOnboardingStubHold`
  /// (the UI tests) a load holds until the release notification arrives, so progress stays on
  /// screen however slow the simulator is; a fixed delay could run out before XCUITest looked.
  @MainActor
  enum OnboardingStub {
    /// Whether loads hold without `-PulseOnboardingStubHold`. Flip to make holding the default.
    static let holdsByDefault = false
    static let autoReleaseDelay: Duration = .seconds(3)

    /// The stub actions `arguments` ask for, or nil when they don't name a stub.
    static func actions(arguments: [String]) -> OnboardingActions? {
      guard let index = arguments.firstIndex(of: OnboardingStubSignal.stubArgument), index + 1 < arguments.count
      else { return nil }
      let succeed: Bool
      switch arguments[index + 1] {
      case "succeed": succeed = true
      case "fail": succeed = false
      default: return nil
      }
      let wait = loadWait(holds: holdsByDefault || arguments.contains(OnboardingStubSignal.holdArgument))
      struct StubFailure: Error {}
      @MainActor func work() async throws {
        try await wait()
        if !succeed { throw StubFailure() }
      }
      return OnboardingActions(
        loadStarterCatalog: { try await BundledStarterCatalogProvider().loadCatalog() },
        subscribe: { _ in try await work() },
        importOPML: { _ in try await work() },
        pickOPML: { .success(Data("<opml version=\"2.0\"/>".utf8)) })
    }

    /// Both waits throw `CancellationError` when the load's task is cancelled, which onboarding
    /// treats as "back to welcome".
    @MainActor
    private static func loadWait(holds: Bool) -> @MainActor () async throws -> Void {
      guard holds else { return { try await Task.sleep(for: autoReleaseDelay) } }
      let latch = StubLoadLatch()
      StubReleaseListener.start(opening: latch)
      return { try await latch.wait() }
    }
  }

  /// Holds callers until `open()`, then lets every caller through for the rest of the launch. A
  /// waiter whose task is cancelled leaves at once with `CancellationError`.
  @MainActor
  final class StubLoadLatch {
    private var isOpen = false
    private var nextID = 0
    private var waiters: [Int: CheckedContinuation<Void, any Error>] = [:]

    func wait() async throws {
      if isOpen { return }
      try Task.checkCancellation()
      let id = nextID
      nextID += 1
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
          park(continuation, id: id)
        }
      } onCancel: {
        Task { @MainActor in self.cancel(id) }
      }
    }

    func open() {
      isOpen = true
      let released = waiters.values
      waiters = [:]
      released.forEach { $0.resume() }
    }

    /// A task cancelled after `checkCancellation()` but before it parked throws here: its cancel
    /// hop runs after this and finds nothing to remove.
    private func park(_ continuation: CheckedContinuation<Void, any Error>, id: Int) {
      if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else { waiters[id] = continuation }
    }

    private func cancel(_ id: Int) {
      waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
  }

  /// Opens a latch when `OnboardingStubSignal.releaseNotification` is posted (Darwin notify
  /// center, so the UI test runner process can post it). Lives for the rest of the launch.
  @MainActor
  final class StubReleaseListener {
    private let latch: StubLoadLatch

    private init(latch: StubLoadLatch) { self.latch = latch }

    static func start(opening latch: StubLoadLatch) {
      // Retained for the launch: the notify center holds only the raw observer pointer.
      let observer = Unmanaged.passRetained(StubReleaseListener(latch: latch)).toOpaque()
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), observer,
        { _, observer, _, _, _ in
          guard let observer else { return }
          let listener = Unmanaged<StubReleaseListener>.fromOpaque(observer).takeUnretainedValue()
          Task { @MainActor in listener.latch.open() }
        },
        OnboardingStubSignal.releaseNotification as CFString, nil, .deliverImmediately)
    }
  }
#endif
