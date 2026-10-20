import Foundation

/// Where Today's inputs come from: the app's library (SyncStore in production, a fake in tests).
/// A port only; the composer itself stays pure. Shared by the Today screen and the widget bridge
/// (AUR-55), so both compose from the same rows and the same settings.
public protocol TodayLibraryProviding: Sendable {
  /// The user's Today settings (sectioning, window, read filter).
  func todaySettings() async throws -> TodaySettings

  /// Every feed and folder, plus the items first stored at or after `cutoff`.
  ///
  /// `cutoff` is a safe pre-filter, never a rule: an item's ``TodayItem/effectiveDate`` is at most
  /// its `firstSeenAt`, so an item first seen before `now - window` can't be in Today's window.
  /// Returning more items than asked for is allowed; the composer applies the real window.
  func todayLibrary(itemsSeenSince cutoff: Date) async throws -> TodayLibrarySnapshot
}
