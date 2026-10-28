import Foundation
import TodayComposer
#if canImport(os)
import os
#endif

/// The WidgetBridge (AUR-55, story 115). After a refresh has written to the library it composes
/// Today with ``TodayComposer`` from the library's Today inputs, writes a ``TodayWidgetSnapshot``
/// (hero + up to `cardLimit` cards) to the app-group store, then asks WidgetKit to reload the Today
/// widget's timelines when the content changed. Widgets only read that snapshot; they never fetch
/// feeds themselves.
///
/// Runs from the post-refresh step (`PostRefreshStep`, FeedRefreshPipeline), once per post-refresh
/// step. That is usually once per refresh, but overlapping steps can run concurrently (e.g. a
/// batch's step and a Retry Now's, a pull catch-up's or a first-run catch-up's,
/// AUR-71/AUR-74/AUR-75).
///
/// Ordering guarantee: updates run one after another, never interleaved, and each one reads the
/// library only after the previous one has written. A caller that arrives while an update is
/// waiting to start joins it (that update hasn't read yet, so it sees everything written before
/// the call), so a burst of steps costs at most one running plus one queued compose. The snapshot
/// therefore always ends up composed from a library read that happened after the latest
/// `refreshDidWrite()` call began: an older compose never overwrites a newer one.
///
/// If the library can't be read or the snapshot can't be written, the previous snapshot stays and
/// no reload is requested.
public actor TodayWidgetBridge {
  private let library: any TodayLibraryProviding
  private let store: any WidgetSnapshotStoring
  private let reloader: any WidgetTimelineReloading
  private let clock: any TodayClock
  private let calendar: Calendar
  private let cardLimit: Int
  private let kind: String

  /// The latest scheduled update; the next one starts only after it has finished.
  private var tail: Task<Void, Never>?
  /// The scheduled update that hasn't started reading yet, which new callers join.
  private var queued: (id: Int, task: Task<TodayWidgetSnapshot, any Error>)?
  private var nextID = 0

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
      // Private: file errors carry paths, which include the user name on macOS.
      Self.logger.error("Today widget snapshot not updated: \(String(describing: error), privacy: .private)")
      #endif
    }
  }

  /// Composes, writes and (if the content changed) reloads; returns what was written. Throws,
  /// before writing or reloading, if the library can't be read, and before reloading if the write
  /// fails. Serialised as described on the type; runs to completion even if the caller is
  /// cancelled (a cancelled refresh that wrote items still reaches widgets, AUR-38).
  @discardableResult
  public func update() async throws -> TodayWidgetSnapshot {
    if let queued {
      joinCount += 1
      return try await queued.task.value
    }
    let previous = tail
    nextID += 1
    let id = nextID
    let task = Task { [previous] in
      await previous?.value
      return try await self.run(id)
    }
    queued = (id, task)
    tail = Task { _ = await task.result }
    return try await task.value
  }

  /// Whether an update is scheduled but hasn't started reading (tests).
  var hasQueuedUpdate: Bool { queued != nil }
  /// How many calls joined an already queued update (tests).
  private(set) var joinCount = 0

  private func run(_ id: Int) async throws -> TodayWidgetSnapshot {
    if queued?.id == id { queued = nil }  // from here on, new callers schedule a later update
    let now = clock.now
    let inputs = try await library.todayInputs(now: now)
    let layout = TodayComposer.compose(inputs.library, settings: inputs.settings, now: now, calendar: calendar)
    let snapshot = TodayWidgetSnapshot(layout: layout, cardLimit: cardLimit)
    // An unreadable previous snapshot counts as changed.
    let previous = try? store.read()
    try store.write(snapshot)  // always, so generatedAt stays fresh
    if previous.map({ !snapshot.hasSameContent(as: $0) }) ?? true {
      reloader.reloadTimelines(ofKind: kind)
    }
    return snapshot
  }
}
