import Foundation

/// Today's composer inputs read together: the user's settings and the library they apply to.
public struct TodayInputs: Equatable, Sendable {
  public var settings: TodaySettings
  public var library: TodayLibrarySnapshot

  public init(settings: TodaySettings = TodaySettings(), library: TodayLibrarySnapshot = TodayLibrarySnapshot()) {
    self.settings = settings
    self.library = library
  }
}

/// Where Today's inputs come from: the app's library (SyncStore in production, a fake in tests).
/// A port only; the composer itself stays pure. Used by the widget bridge (AUR-55), and meant for
/// the Today screen too, so both compose from the same rows and the same settings.
public protocol TodayLibraryProviding: Sendable {
  /// Settings and library in one read, so they are consistent with each other.
  ///
  /// The library holds every feed and folder, and at least every item that can fall inside Today's
  /// window at `now` (``TodaySettings/effectiveWindow`` of the returned settings). A provider may
  /// pre-filter on `firstSeenAt >= now - window`: an item's ``TodayItem/effectiveDate`` is at most
  /// its `firstSeenAt`, so nothing first seen earlier can be in the window. Returning more items is
  /// allowed; the composer applies the real window.
  func todayInputs(now: Date) async throws -> TodayInputs
}
