import Foundation

/// Whether the local library holds any feed (AUR-43). `SyncStore.LibrarySubscriptionPresence`
/// adapts `LibraryQueries.hasSubscriptions(in:)`; Linux tests use a fake.
@MainActor
public protocol SubscriptionPresenceChecking: AnyObject {
  func hasSubscriptions() throws -> Bool
}

/// Confirms that one sync round has completed. If a round is already in flight (for example the
/// launch round), implementations wait for that round's outcome instead of failing.
/// `SyncAvailabilityController` conforms: it is the single round scheduler, so pass it (not the
/// engine) to `OnboardingGate`. Cancelling the task that owns a joined round fails it for every
/// joiner too.
@MainActor
public protocol SyncRoundConfirming: AnyObject {
  func confirmSyncRound() async throws
}

/// Whether first-launch onboarding (StarterCatalog) should run.
public enum OnboardingDecision: Sendable, Equatable {
  /// Show onboarding: no local feed after a confirmed round, or no round could be confirmed.
  case showOnboarding
  /// Skip onboarding: the library holds at least one local `Feed` after a confirmed round.
  case skipOnboarding
}

/// AUR-43: skip onboarding when the library already has subscriptions.
///
/// The check is "any local `Feed` after a confirmed round". After a successful round the local
/// library includes everything CloudKit holds for this Apple ID, so this covers an existing
/// CloudKit library. It also skips for a local-only library (e.g. an OPML import) with an empty
/// cloud. The presence check only counts once a round succeeds (its own, or one already in
/// flight that it joins), so a not-yet-synced empty store never decides alone. If the round
/// fails (offline, no iCloud), onboarding is shown for now (placeholder pending Osniel's decision
/// on the failure policy); picks made there merge with the cloud library on a later round
/// (feeds are keyed by normalized URL).
@MainActor
public enum OnboardingGate {
  public static func decide(
    rounds: some SyncRoundConfirming,
    presence: some SubscriptionPresenceChecking
  ) async -> OnboardingDecision {
    do {
      try await rounds.confirmSyncRound()
      return try presence.hasSubscriptions() ? .skipOnboarding : .showOnboarding
    } catch {
      return .showOnboarding
    }
  }
}
