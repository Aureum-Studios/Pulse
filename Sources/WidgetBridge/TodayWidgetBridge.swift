import Foundation
import TodayComposer
#if canImport(os)
import os
#endif

/// When a compose writes the snapshot relative to its thumbnail downloads (AUR-55 r3 PQ5).
public enum TodayWidgetWriteOrder: Sendable {
  /// The default. Write the snapshot right away with the thumbnails already stored (text-only for
  /// the rest), then download the missing ones in the background and, when any arrive, write the
  /// snapshot again with them in a second, serialized write. That write is dropped if a newer
  /// compose has been written since, and reloads only if the content changed.
  case textFirst
  /// Wait (up to the prefetcher's deadline) for the missing thumbnails, then write once. Not used:
  /// ``TodayWidgetBridge/refreshDidWrite()`` and ``TodayWidgetBridge/update()`` would then wait
  /// for those downloads (up to the deadline). Kept as the one-line alternative to ``textFirst``.
  case afterThumbnails
}

/// The WidgetBridge (AUR-55, story 115). After the library changed (a refresh wrote, the user
/// read, hid or marked all read, or sync applied remote changes) it composes Today with
/// ``TodayComposer`` from the library's Today inputs, writes a ``TodayWidgetSnapshot`` (hero + up
/// to `cardLimit` cards, local thumbnail names only) to the app-group store, then asks WidgetKit to
/// reload the Today widget's timelines when the content changed. Thumbnails download in the
/// background through a ``ThumbnailPrefetcher`` (see ``TodayWidgetWriteOrder``). Widgets only read
/// that snapshot and those files; they never fetch.
///
/// Nobody waits on downloads (r3 B5 / B9, r4 B10). ``refreshDidWrite()`` (the post-refresh step)
/// waits for the text-only snapshot write, which is local work, so a background task is completed
/// only once the snapshot is on disk; it never waits for thumbnails. ``libraryDidChange()``
/// (`LibraryMutations`, `SyncEngine`) only schedules an update and returns, so a mark never waits
/// for the widget. Overlapping calls are common (a batch's step and a Retry Now's, a pull
/// catch-up's or a first-run catch-up's, AUR-71/AUR-74/AUR-75, or a burst of marks).
///
/// Ordering guarantee: updates and thumbnail writes run one after another, never interleaved, and
/// each compose reads the library only after the previous step has written. A call that arrives
/// while a compose is waiting to start joins it (that compose hasn't read yet, so it sees
/// everything written before the call), so a burst costs at most one running plus one queued
/// compose. Every compose write gets the next generation number; a thumbnail write carries the
/// generation of the compose it belongs to and is dropped unless that is still the latest. An
/// older compose (or its thumbnails) therefore never overwrites a newer one.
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
  private let thumbnails: ThumbnailPrefetcher
  private let writeOrder: TodayWidgetWriteOrder

  /// Finishes when the latest scheduled step (compose or thumbnail write) has finished; the next
  /// step starts only after it.
  private var tail: Task<Void, Never>?
  /// The scheduled compose that hasn't started reading yet, which new callers join.
  private var queued: Task<TodayWidgetSnapshot, any Error>?
  /// Compose writes so far; the generation of the snapshot in the store.
  private var generation = 0
  /// Background thumbnail downloads that will schedule a thumbnail write (tracked for tests).
  private var prefetches: [Int: Task<Void, Never>] = [:]
  private var nextPrefetchID = 0

  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "widgets")
  #endif

  /// - Parameters:
  ///   - thumbnails: Downloads card images (into ``FileThumbnailStore`` in the app group). The
  ///     default stores none, so every card is text-only.
  ///   - writeOrder: ``TodayWidgetWriteOrder/textFirst`` unless a test says otherwise.
  public init(
    library: any TodayLibraryProviding,
    store: any WidgetSnapshotStoring,
    reloader: any WidgetTimelineReloading,
    clock: any TodayClock = SystemTodayClock(),
    calendar: Calendar = .current,
    cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit,
    kind: String = TodayWidgetKind.today,
    thumbnails: ThumbnailPrefetcher = .none(),
    writeOrder: TodayWidgetWriteOrder = .textFirst
  ) {
    self.library = library
    self.store = store
    self.reloader = reloader
    self.clock = clock
    self.calendar = calendar
    self.cardLimit = cardLimit
    self.kind = kind
    self.thumbnails = thumbnails
    self.writeOrder = writeOrder
  }

  /// The post-refresh hand-off: runs ``update()`` and returns once its text-only snapshot is
  /// written (or the update failed, which is logged), never waiting for thumbnail downloads. The
  /// coordinator completes a background task after its post-refresh step, so the snapshot is
  /// written before the app is suspended (r4 B10).
  public func refreshDidWrite() async {
    _ = try? await update()
  }

  /// The library changed and was saved (a refresh, a read / hide / mark-all-read through
  /// `LibraryMutations`, or remote changes applied by sync): schedules an update and returns
  /// without waiting for it. A failure is logged, never thrown, so a widget problem never fails or
  /// delays the change that triggered it.
  public func libraryDidChange() async {
    scheduleUpdate()
  }

  /// Schedules a compose (or joins the queued one) and waits for its write: composes, writes,
  /// prunes unreferenced thumbnails and (if the content changed) reloads; returns what was written.
  /// With ``TodayWidgetWriteOrder/textFirst`` (the default) that is the text-only write: the
  /// missing thumbnails download afterwards in the background and aren't waited for. Throws, before
  /// writing or reloading, if the library can't be read, and before reloading if the write fails.
  /// Serialised as described on the type. The compose runs in its own task, so it completes even if
  /// the caller is cancelled (a cancelled refresh that wrote items still reaches widgets, AUR-38);
  /// a cancelled caller just stops waiting.
  @discardableResult
  public func update() async throws -> TodayWidgetSnapshot {
    try await scheduleCompose().value
  }

  /// Test seam: returns once no step is scheduled or running and no thumbnail download that would
  /// schedule one is pending.
  func waitUntilIdle() async {
    while true {
      let tail = tail
      let prefetches = Array(prefetches.values)
      for prefetch in prefetches { await prefetch.value }
      await tail?.value
      if self.tail == tail && self.prefetches.isEmpty { return }
    }
  }

  /// Test seam: whether a compose is scheduled but hasn't started reading.
  var hasQueuedUpdate: Bool { queued != nil }
  /// Test seam only: how many calls joined an already queued compose. Not used by the bridge.
  private(set) var joinCount = 0

  private func scheduleUpdate() {
    _ = scheduleCompose()
  }

  private func scheduleCompose() -> Task<TodayWidgetSnapshot, any Error> {
    if let queued {
      joinCount += 1
      return queued
    }
    let task = enqueue {
      do {
        return try await self.compose()
      } catch {
        Self.log("Today widget snapshot not updated", error)
        throw error
      }
    }
    queued = task
    return task
  }

  /// Runs `step` after every step scheduled before it.
  private func enqueue<Result: Sendable>(
    _ step: @escaping @Sendable () async throws -> Result
  ) -> Task<Result, any Error> {
    let previous = tail
    let task = Task {
      await previous?.value  // its outcome belongs to its own callers
      return try await step()
    }
    tail = Task { _ = await task.result }
    return task
  }

  private func compose() async throws -> TodayWidgetSnapshot {
    queued = nil  // this is the queued compose; from here on, new callers schedule a later one
    let now = clock.now
    let inputs = try await library.todayInputs(now: now)
    let layout = TodayComposer.compose(inputs.library, settings: inputs.settings, now: now, calendar: calendar)
    let selection = TodayWidgetSelection(layout: layout, cardLimit: cardLimit)
    let urls = selection.thumbnailURLs
    let names: [URL: String]
    switch writeOrder {
    case .textFirst: names = await thumbnails.storedNames(for: urls)
    case .afterThumbnails: names = await thumbnails.fetch(urls)
    }
    let snapshot = try await write(selection, thumbnails: names)
    generation += 1
    if writeOrder == .textFirst, urls.contains(where: { names[$0] == nil }) {
      prefetchThenWrite(selection, written: names, generation: generation)
    }
    return snapshot
  }

  /// Downloads `selection`'s missing thumbnails in the background; if any arrive beyond the
  /// `written` ones, schedules a thumbnail write for `generation`.
  private func prefetchThenWrite(_ selection: TodayWidgetSelection, written: [URL: String], generation: Int) {
    let id = nextPrefetchID
    nextPrefetchID += 1
    let thumbnails = thumbnails
    prefetches[id] = Task {
      let stored = await thumbnails.fetch(selection.thumbnailURLs)
      if stored.count > written.count {
        _ = enqueue { try await self.writeThumbnails(selection, generation: generation) }
      }
      prefetches[id] = nil
    }
  }

  /// The second write of ``TodayWidgetWriteOrder/textFirst``: the same selection with the
  /// thumbnails now stored. Dropped when a newer compose has been written since.
  private func writeThumbnails(_ selection: TodayWidgetSelection, generation: Int) async throws {
    guard generation == self.generation else { return }
    do {
      _ = try await write(selection, thumbnails: thumbnails.storedNames(for: selection.thumbnailURLs))
    } catch {
      Self.log("Today widget thumbnails not written", error)
      throw error
    }
  }

  /// Writes `selection`'s snapshot, prunes thumbnails no longer selected, and reloads when the
  /// content changed. A failed prune is logged and doesn't fail the write.
  private func write(_ selection: TodayWidgetSelection, thumbnails names: [URL: String]) async throws
    -> TodayWidgetSnapshot
  {
    let snapshot = selection.snapshot(thumbnails: names)
    let previous = try? store.read()  // an unreadable previous snapshot counts as changed
    try store.write(snapshot)  // always, so generatedAt stays fresh
    do {
      try await thumbnails.prune(keeping: thumbnails.fileNames(for: selection.thumbnailURLs))
    } catch {
      Self.log("Unused widget thumbnails not removed", error)
    }
    if previous.map({ !snapshot.hasSameContent(as: $0) }) ?? true {
      reloader.reloadTimelines(ofKind: kind)
    }
    return snapshot
  }

  private static func log(_ message: StaticString, _ error: any Error) {
    #if canImport(os)
    // Private: file errors carry paths, which include the user name on macOS.
    logger.error("\(String(describing: message), privacy: .public): \(String(describing: error), privacy: .private)")
    #endif
  }
}
