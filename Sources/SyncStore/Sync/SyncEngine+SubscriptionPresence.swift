import Foundation
import SwiftData
import SyncAvailability

/// AUR-43 presence check for `OnboardingGate`. Unsubscribed feeds are deleted locally when their
/// tombstone applies, so any local `Feed` is a live subscription.
extension SyncEngine: SubscriptionPresenceChecking {
  public func hasSubscriptions() throws -> Bool {
    try context.fetchCount(FetchDescriptor<Feed>()) > 0
  }
}
