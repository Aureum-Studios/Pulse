import Foundation

/// Single owner of the app's long-running sync work (AUR-69): `start()` followed by platform
/// monitoring. Every window may call ``activate()``; the work starts once, in a task owned by this
/// object rather than by any window, so closing a window doesn't stop it and opening another
/// doesn't start a second, concurrent copy.
@MainActor
public final class SyncLifecycle {
  /// The running (or finished) work; `nil` until the first ``activate()``.
  public private(set) var task: Task<Void, Never>?
  private let work: @MainActor () async -> Void

  public init(work: @escaping @MainActor () async -> Void) {
    self.work = work
  }

  /// Idempotent: starts the work on the first call, does nothing afterwards.
  public func activate() {
    guard task == nil else { return }
    task = Task { [work] in await work() }
  }
}

extension SyncLifecycle {
  /// `start()` then platform-signal monitoring for `controller` (Apple platforms).
  public convenience init(controller: SyncAvailabilityController) {
    self.init {
      await controller.start()
      #if canImport(CloudKit) && canImport(Network)
        await controller.monitorPlatformSignals()
      #endif
    }
  }
}
