import Foundation
import TodayComposer
#if canImport(os)
import os
#endif

/// The WidgetBridge (AUR-55, story 115). After the library changed (a refresh wrote, the user
/// read, hid or marked all read, or sync applied remote changes) it composes Today with
/// ``TodayComposer`` from the library's Today inputs, downloads the kept cards' thumbnails into the
/// app group, writes a ``TodayWidgetSnapshot`` (hero + up to `cardLimit` cards, local thumbnail
/// names only) to the app-group store, then asks WidgetKit to reload the Today widget's timelines
/// when the content changed. Widgets only read that snapshot and those files; they never fetch.
///
/// Runs from the post-refresh step (`PostRefreshStep`, FeedRefreshPipeline) and from
/// `LibraryMutations` / `SyncEngine` after they save. Overlapping calls are common (e.g. a batch's
/// step and a Retry Now's, a pull catch-up's or a first-run catch-up's, AUR-71/AUR-74/AUR-75, or a
/// burst of marks).
///
/// Ordering guarantee: updates run one after another, never interleaved, and each one reads the
/// library only after the previous one has written. A caller that arrives while an update is
/// waiting to start joins it (that update hasn't read yet, so it sees everything written before
/// the call), so a burst of steps or library changes costs at most one running plus one queued
/// compose. The snapshot therefore always ends up composed from a library read that happened
/// after the latest call began: an older compose never overwrites a newer one.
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
  private let thumbnails: any ThumbnailStoring
  private let maxConcurrentThumbnailDownloads: Int

  /// The latest scheduled update; the next one starts only after it has finished.
  private var tail: Task<TodayWidgetSnapshot, any Error>?
  /// The scheduled update that hasn't started reading yet, which new callers join.
  private var queued: Task<TodayWidgetSnapshot, any Error>?

  #if canImport(os)
  private static let logger = Logger(subsystem: "studios.aureum.pulse", category: "widgets")
  #endif

  /// - Parameters:
  ///   - thumbnails: Where card images are downloaded to (``FileThumbnailStore`` in the app
  ///     group). The default stores none, so every card is text-only.
  ///   - maxConcurrentThumbnailDownloads: Downloads in flight at once during one update.
  public init(
    library: any TodayLibraryProviding,
    store: any WidgetSnapshotStoring,
    reloader: any WidgetTimelineReloading,
    clock: any TodayClock = SystemTodayClock(),
    calendar: Calendar = .current,
    cardLimit: Int = TodayWidgetSnapshot.defaultCardLimit,
    kind: String = TodayWidgetKind.today,
    thumbnails: any ThumbnailStoring = NoThumbnailStore(),
    maxConcurrentThumbnailDownloads: Int = 3
  ) {
    self.library = library
    self.store = store
    self.reloader = reloader
    self.clock = clock
    self.calendar = calendar
    self.cardLimit = cardLimit
    self.kind = kind
    self.thumbnails = thumbnails
    self.maxConcurrentThumbnailDownloads = max(1, maxConcurrentThumbnailDownloads)
  }

  /// The post-refresh hand-off; same as ``libraryDidChange()``.
  public func refreshDidWrite() async {
    await libraryDidChange()
  }

  /// The library changed and was saved (a refresh, a read / hide / mark-all-read through
  /// `LibraryMutations`, or remote changes applied by sync): ``update()``, logging (never
  /// throwing) a failure, so a widget problem never fails the change that triggered it.
  public func libraryDidChange() async {
    do {
      try await update()
    } catch {
      #if canImport(os)
      // Private: file errors carry paths, which include the user name on macOS.
      Self.logger.error("Today widget snapshot not updated: \(String(describing: error), privacy: .private)")
      #endif
    }
  }

  /// Composes, downloads the kept cards' thumbnails, writes, prunes unreferenced thumbnails and
  /// (if the content changed) reloads; returns what was written. Throws, before writing or
  /// reloading, if the library can't be read, and before reloading if the write fails. A failed
  /// thumbnail download only makes that card text-only. Serialised as described on the type; runs
  /// to completion even if the caller is cancelled (a cancelled refresh that wrote items still
  /// reaches widgets, AUR-38).
  @discardableResult
  public func update() async throws -> TodayWidgetSnapshot {
    if let queued {
      joinCount += 1
      return try await queued.value
    }
    let previous = tail
    let task = Task {
      _ = await previous?.result  // its outcome belongs to its own callers
      return try await self.run()
    }
    queued = task
    tail = task
    return try await task.value
  }

  /// Test seam: whether an update is scheduled but hasn't started reading.
  var hasQueuedUpdate: Bool { queued != nil }
  /// Test seam only: how many calls joined an already queued update. Not used by the bridge.
  private(set) var joinCount = 0

  private func run() async throws -> TodayWidgetSnapshot {
    queued = nil  // this is the queued update; from here on, new callers schedule a later one
    let now = clock.now
    let inputs = try await library.todayInputs(now: now)
    let layout = TodayComposer.compose(inputs.library, settings: inputs.settings, now: now, calendar: calendar)
    let sources = TodayWidgetSnapshot.thumbnailSources(layout: layout, cardLimit: cardLimit)
    let stored = await downloadThumbnails(sources.map(\.url))
    let names = Dictionary(
      sources.compactMap { source in stored[source.url].map { (source.itemID, $0) } },
      uniquingKeysWith: { first, _ in first })
    let snapshot = TodayWidgetSnapshot(layout: layout, cardLimit: cardLimit, thumbnails: names)
    // An unreadable previous snapshot counts as changed.
    let previous = try? store.read()
    try store.write(snapshot)  // always, so generatedAt stays fresh
    do {
      try thumbnails.prune(keeping: Set(names.values))
    } catch {
      #if canImport(os)
      Self.logger.error("Unused widget thumbnails not removed: \(String(describing: error), privacy: .private)")
      #endif
    }
    if previous.map({ !snapshot.hasSameContent(as: $0) }) ?? true {
      reloader.reloadTimelines(ofKind: kind)
    }
    return snapshot
  }

  /// Each distinct URL once, at most `maxConcurrentThumbnailDownloads` at a time; failures are
  /// simply missing from the result.
  private func downloadThumbnails(_ urls: [URL]) async -> [URL: String] {
    var unique: [URL] = []
    for url in urls where !unique.contains(url) { unique.append(url) }
    guard !unique.isEmpty else { return [:] }
    let thumbnails = thumbnails
    return await withTaskGroup(of: (URL, String?).self) { group in
      var next = 0
      func start() {
        let url = unique[next]
        next += 1
        group.addTask { (url, await thumbnails.thumbnail(for: url)) }
      }
      while next < min(maxConcurrentThumbnailDownloads, unique.count) { start() }
      var names: [URL: String] = [:]
      while let (url, name) = await group.next() {
        if let name { names[url] = name }
        if next < unique.count { start() }
      }
      return names
    }
  }
}
