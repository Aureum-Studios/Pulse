import Foundation
import Observation

/// What the reader reads and writes in the library, apart from read state (AUR-50). The app
/// conforms its SwiftData store (`SyncStoreReader`); tests use a fake.
@MainActor
public protocol ReaderLibrary: AnyObject {
  /// The item as the reader shows it, or `nil` when it no longer exists.
  func article(id: String) throws -> ReaderArticle?
  /// `Settings.textSize` (remembered and synced, stories 69/70).
  func storedTextSize() throws -> Double
  func setTextSize(_ size: Double) throws
  func setStarred(_ starred: Bool, itemID: String, at date: Date) throws
  func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) throws
}

/// The one read/unread write path. Same requirement as SyncStore's `LibraryMutations.setRead`
/// (AUR-55), which conforms as-is, so the reader never keeps a read-state path of its own.
@MainActor
public protocol ReaderReadStateWriting: AnyObject {
  func setRead(_ read: Bool, itemID: String, at date: Date) async throws
}

/// A horizontal swipe in the reader: left goes to the next item of the source list.
public enum ReaderSwipe: Sendable, Equatable {
  case next, previous

  /// Minimum horizontal travel, in points, for a drag to page.
  public static let minimumDistance: Double = 60

  /// Classifies a finished drag by its translation: mostly horizontal (at least twice as far
  /// across as down) and at least ``minimumDistance`` long; leftward is next. Anything else is
  /// scrolling, not paging.
  public init?(dx: Double, dy: Double) {
    guard abs(dx) >= Self.minimumDistance, abs(dx) >= 2 * abs(dy) else { return nil }
    self = dx < 0 ? .next : .previous
  }
}

/// Where loading the reader page stands (AUR-50 r1, B4). A failed fetch (`loadFailed`) is not a
/// missing item: the view offers Try Again for it.
public enum ReaderLoadState: Sendable, Equatable {
  case loading, loaded, missing, loadFailed
}

/// One open reader page: the article, its controls and their actions (stories 65–77). Swiping is
/// a new page: the caller opens ``next`` / ``previous`` and gets a new session.
@MainActor
@Observable
public final class ReaderSession {
  public let context: ReaderPagingContext<String>
  public private(set) var article: ReaderArticle?
  public private(set) var textSize: Double = 1.0
  /// Loading / loaded / missing (no item for ``context``'s current id) / loadFailed (the fetch threw).
  public private(set) var loadState: ReaderLoadState = .loading
  /// A write failed; the shown state is re-read from the library, so it never claims a change
  /// that was not stored. The view shows an alert and resets this.
  public var actionFailed = false

  @ObservationIgnored private let library: any ReaderLibrary
  @ObservationIgnored private let readState: any ReaderReadStateWriting
  @ObservationIgnored private let titles: ReaderControl.Titles
  @ObservationIgnored private let clock: () -> Date
  /// Tail of the serialized read-state writes (B5): each waits for the one before it.
  @ObservationIgnored private var readWrites: Task<Void, Never>?
  /// The read value the queued toggles lead to, so a tap during an in-flight write flips from the
  /// intended state, not the stale stored one. `nil` when no toggle is queued.
  @ObservationIgnored private var intendedRead: Bool?
  /// Counts queued toggles. A finished write clears ``intendedRead`` only if no newer toggle was
  /// queued after it, so a value that repeats (false -> true -> false) can't clear it early (B1-r2).
  @ObservationIgnored private var readToggleGeneration: UInt64 = 0
  /// An explicit toggle was asked for; ``open()``'s auto-mark-read then yields to it.
  @ObservationIgnored private var userToggledRead = false

  public init(
    context: ReaderPagingContext<String>, library: any ReaderLibrary, readState: any ReaderReadStateWriting,
    titles: ReaderControl.Titles = .english, clock: @escaping () -> Date = Date.init
  ) {
    self.context = context
    self.library = library
    self.readState = readState
    self.titles = titles
    self.clock = clock
  }

  public var itemID: String { context.currentItemID }
  public var next: ReaderPagingContext<String>? { context.advanced() }
  public var previous: ReaderPagingContext<String>? { context.retreated() }

  /// Where a swipe goes (stories 76/77); `nil` at either end of the list.
  public func context(after swipe: ReaderSwipe) -> ReaderPagingContext<String>? {
    switch swipe {
    case .next: next
    case .previous: previous
    }
  }

  /// Loads the article and text size, then marks an unread article read (story 74). Also Try Again
  /// after ``ReaderLoadState/loadFailed``.
  public func open() async {
    loadState = .loading
    textSize = (try? library.storedTextSize()) ?? 1.0
    do {
      article = try library.article(id: itemID)
      loadState = article == nil ? .missing : .loaded
    } catch {
      article = nil
      loadState = .loadFailed
      return
    }
    guard let article, !article.isRead else { return }
    await serializeRead {
      // An explicit toggle decides the read state; the automatic mark never overrides it.
      guard !self.userToggledRead, self.article?.isRead == false else { return }
      await self.writeRead(true)
    }
  }

  /// Flips read / unread. Taps are serialized: each flips the state the taps before it lead to,
  /// so rapid taps alternate instead of repeating a stale value.
  public func toggleRead() async {
    guard let article else { return }
    userToggledRead = true
    let target = !(intendedRead ?? article.isRead)
    intendedRead = target
    readToggleGeneration &+= 1
    let generation = readToggleGeneration
    await serializeRead {
      if self.article?.isRead != target {
        await self.writeRead(target)
      }
      if self.readToggleGeneration == generation { self.intendedRead = nil }
    }
  }

  /// Runs `operation` after every read-state write queued before it.
  private func serializeRead(_ operation: @escaping @MainActor () async -> Void) async {
    let previous = readWrites
    let task = Task { @MainActor in
      await previous?.value
      await operation()
    }
    readWrites = task
    await task.value
  }

  public func toggleStar() {
    guard let article else { return }
    write { try library.setStarred(!article.isStarred, itemID: itemID, at: clock()) }
  }

  public func toggleSave() {
    guard let article else { return }
    write { try library.setSavedForLater(!article.isSavedForLater, itemID: itemID, at: clock()) }
  }

  public func adjustTextSize(by steps: Int) {
    let size = ReaderStylesheet.adjustedTextSize(textSize, by: steps)
    guard size != textSize else { return }
    do {
      try library.setTextSize(size)
      textSize = size
    } catch {
      actionFailed = true
    }
  }

  public var canIncreaseTextSize: Bool { ReaderStylesheet.adjustedTextSize(textSize, by: 1) != textSize }
  public var canDecreaseTextSize: Bool { ReaderStylesheet.adjustedTextSize(textSize, by: -1) != textSize }

  // Controls, header and Share are derived from the article directly: building the rendered
  // document would sanitize the whole body on every read (B7). `ReaderWebView` renders the body.

  public var controls: [ReaderControl] { article.map(ReaderDocumentBuilder.controls(for:)) ?? [] }
  /// The header above the body; ``ReaderWebView`` renders it (escaped) itself.
  public var header: ReaderHeader? { article.map { ReaderDocumentBuilder.header(for: $0) } }
  /// Unsanitized feed HTML (or summary); ``ReaderWebView`` sanitizes it.
  public var bodyHTML: String {
    guard let article else { return "" }
    return ReaderDocumentBuilder.nonBlank(article.contentHTML) ?? ReaderDocumentBuilder.nonBlank(article.summary) ?? ""
  }

  /// The item link when it is a web link (story 71); `nil` hides Share.
  public var shareURL: URL? { controls.contains(.share) ? article?.link : nil }

  public func openOriginal(on platform: ReaderPlatform) -> OpenOriginalDestination? {
    OpenOriginal.destination(for: article?.link, on: platform)
  }

  public var starTitle: String { ReaderControl.starTitle(isStarred: article?.isStarred ?? false, titles: titles) }
  public var saveTitle: String {
    ReaderControl.saveTitle(isSavedForLater: article?.isSavedForLater ?? false, titles: titles)
  }
  public var toggleReadTitle: String { ReaderControl.toggleReadTitle(isRead: article?.isRead ?? false, titles: titles) }

  private func writeRead(_ read: Bool) async {
    do {
      try await readState.setRead(read, itemID: itemID, at: clock())
    } catch {
      actionFailed = true
    }
    reload()
  }

  private func write(_ change: () throws -> Void) {
    do { try change() } catch { actionFailed = true }
    reload()
  }

  /// Re-reads the shown state after a write. A failed re-read keeps the last shown article and is
  /// reported as a failed change; it never turns the page into "missing".
  private func reload() {
    do {
      article = try library.article(id: itemID)
      if loadState == .loaded || loadState == .missing {
        loadState = article == nil ? .missing : .loaded
      }
    } catch {
      actionFailed = true
    }
  }
}
