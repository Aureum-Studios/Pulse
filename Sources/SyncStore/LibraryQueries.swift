import Foundation
import SwiftData
import SyncAvailability

/// Whole-library questions, in the style of ``UnreadQueries``. Nonisolated; call on the
/// context's own actor.
public enum LibraryQueries {
  /// Whether the local library holds any feed. Unsubscribe tombstones delete the local `Feed`
  /// when they apply, so every local `Feed` is a live subscription.
  public static func hasSubscriptions(in context: ModelContext) throws -> Bool {
    try context.fetchCount(FetchDescriptor<Feed>()) > 0
  }
}

/// Adapts ``LibraryQueries/hasSubscriptions(in:)`` to `OnboardingGate`'s presence port (AUR-43).
@MainActor
public final class LibrarySubscriptionPresence: SubscriptionPresenceChecking {
  private let context: ModelContext

  public init(context: ModelContext) {
    self.context = context
  }

  public func hasSubscriptions() throws -> Bool {
    try LibraryQueries.hasSubscriptions(in: context)
  }
}
