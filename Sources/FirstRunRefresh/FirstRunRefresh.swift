import SyncAvailability

#if canImport(os)
  import os
#endif

/// The refresh when first run ends (AUR-74, AUR-79). After first run the launch refresh may have
/// run against an emptier library, so when first run ends, once, it refreshes the library if it
/// has feeds at that moment: added in onboarding, synced while onboarding showed (e.g. after the
/// gate timed out), or the reason the gate skipped onboarding.
///
/// - `presence` answers "does the library have feeds?" (the gate's port, AUR-43). It is read
///   when first run ends, not tracked. An empty library runs nothing and doesn't use up the
///   refresh. A failed read logs the error and refreshes anyway (PQ3): over a library that has
///   feeds that's the pass it needed; over an empty one it fetches nothing and runs the
///   post-refresh step with an empty report, which is harmless. Skipping could leave the first
///   home without items.
/// - `refreshLibrary` is awaited at most once per first run. The app runs one `RefreshCoordinator`
///   pass with `.firstRunFinished`, so its rules apply: bounded concurrency, per-host permits,
///   FeedHealth, joining a pass already running, the post-refresh step.
/// - The once-only flag is taken before the refresh is awaited, so a second end during it doesn't
///   start another (defence in depth: the presentation ends first run once).
@MainActor
public final class FirstRunRefresh {
  private let presence: any SubscriptionPresenceChecking
  private let refreshLibrary: @MainActor () async -> Void
  /// Whether first run already took its one refresh; set before it's awaited.
  private var didRefresh = false

  /// The task the last ``firstRunDidEnd()`` started; `nil` until first run ends. Kept so it can
  /// be awaited (the integration and wiring tests). Dropping it wouldn't cancel the refresh.
  public private(set) var pass: Task<Void, Never>?

  public init(
    presence: any SubscriptionPresenceChecking,
    refreshLibrary: @escaping @MainActor () async -> Void
  ) {
    self.presence = presence
    self.refreshLibrary = refreshLibrary
  }

  /// Call when first run ends: onboarding dismissed (load done or the flow's Skip), or the gate
  /// skipped it because the library already has feeds. Starts a task, kept in ``pass``, that
  /// refreshes once if the library has feeds. The task is owned here, not by a window's `.task`,
  /// so the window swapping to the main screen doesn't cancel it. A feed a skipped load adds
  /// after this may wait for the next refresh.
  public func firstRunDidEnd() {
    pass = Task { await self.refreshIfLibraryHasFeeds() }
  }

  private func refreshIfLibraryHasFeeds() async {
    guard !didRefresh, libraryMayHaveFeeds() else { return }
    didRefresh = true
    await refreshLibrary()
  }

  /// Whether the library holds a feed right now (the gate's question, AUR-43); `true` if the read
  /// fails.
  private func libraryMayHaveFeeds() -> Bool {
    do {
      return try presence.hasSubscriptions()
    } catch {
      Self.log("Library read failed; refreshing anyway", error)
      return true
    }
  }

  #if canImport(os)
    private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "refresh")
  #endif

  private static func log(_ message: String, _ error: any Error) {
    #if canImport(os)
      logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .private)")
    #endif
  }
}
