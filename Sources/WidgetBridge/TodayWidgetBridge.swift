import Foundation
import TodayComposer
#if canImport(os)
import os
#endif

/// The WidgetBridge (AUR-55, story 115). After a refresh has written to the library it composes
/// Today with ``TodayComposer`` from the same inputs the Today screen uses, writes a
/// ``TodayWidgetSnapshot`` (hero + up to `cardLimit` cards) to the app-group store, then asks
/// WidgetKit to reload the Today widget's timelines. Widgets only read that snapshot; they never
/// fetch feeds themselves.
///
/// Runs from the post-refresh step (`PostRefreshStep`, FeedRefreshPipeline), once per finished
/// refresh. An actor, so overlapping post-refresh steps write and reload one at a time. If the
/// library can't be read or the snapshot can't be written, the previous snapshot stays and no
/// reload is requested.
public actor TodayWidgetBridge {
  private let library: any TodayLibraryProviding
  private let store: any WidgetSnapshotStoring
  private let reloader: any WidgetTimelineReloading
  private let clock: any TodayClock
  private let calendar: Calendar
  private let cardLimit: Int
  private let kind: String

  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "widgets")
  #endif

  public init(
    library: any TodayLibraryProviding,
    store: any WidgetSnapshotStoring,
    reloader: any WidgetTimelineReloading,
    clock: any TodayClock = SystemTodayClock(),
    calendar: Calendar = .current,
    cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit,
    kind: String = TodayWidgetKind.today
  ) {
    self.library = library
    self.store = store
    self.reloader = reloader
    self.clock = clock
    self.calendar = calendar
    self.cardLimit = cardLimit
    self.kind = kind
  }

  /// The post-refresh hand-off: ``update()``, logging (never throwing) a failure.
  public func refreshDidWrite() async {
    do {
      try await update()
    } catch {
      #if canImport(os)
      Self.logger.error(
        "Today widget snapshot not updated: \(String(describing: error), privacy: .public)")
      #endif
    }
  }

  /// Composes, writes and reloads; returns what was written. Throws, before writing or reloading,
  /// if the library can't be read, and before reloading if the write fails.
  @discardableResult
  public func update() async throws -> TodayWidgetSnapshot {
    let settings = try await library.todaySettings()
    let now = clock.now
    let snapshot = try await library.todayLibrary(
      itemsSeenSince: now.addingTimeInterval(-settings.effectiveWindow))
    let layout = TodayComposer.compose(snapshot, settings: settings, now: now, calendar: calendar)
    let widget = TodayWidgetSnapshot(layout: layout, cardLimit: cardLimit)
    try store.write(widget)
    reloader.reloadTimelines(ofKind: kind)
    return widget
  }
}
