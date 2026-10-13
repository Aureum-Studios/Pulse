import Foundation

/// Answers "does this device's library already hold feed subscriptions?" (AUR-43).
/// `SyncStore.SyncEngine` conforms (counts subscribed feeds in SwiftData); Linux tests use a fake.
@MainActor
public protocol SubscriptionPresenceChecking: AnyObject {
  func hasSubscriptions() throws -> Bool
}

/// Whether first-launch onboarding (StarterCatalog) should run.
public enum OnboardingDecision: Sendable, Equatable {
  /// Show onboarding: the library is empty, or sync couldn't confirm what CloudKit holds.
  case showOnboarding
  /// Skip onboarding: a confirmed sync round brought this Apple ID's subscriptions down.
  case skipOnboarding
}

/// AUR-43: skip onboarding when CloudKit already has subscriptions for this Apple ID.
///
/// Short-circuits only once sync *confirms*: a full round must succeed before the presence check
/// counts, so a stale or empty local store never skips onboarding on its own. If the round fails
/// (offline, no iCloud account), onboarding is shown; whatever the user picks there merges with
/// the cloud library on a later round (feeds are keyed by normalized URL), so nothing is lost.
@MainActor
public enum OnboardingGate {
  public static func decide(
    using engine: some SyncRoundRunning & SubscriptionPresenceChecking
  ) async -> OnboardingDecision {
    do {
      try await engine.runSyncRound()
      return try engine.hasSubscriptions() ? .skipOnboarding : .showOnboarding
    } catch {
      return .showOnboarding
    }
  }
}
