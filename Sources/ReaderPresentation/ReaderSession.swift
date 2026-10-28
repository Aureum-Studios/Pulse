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

/// One open reader page: the article, its controls and their actions (stories 65–77). Swiping is
/// a new page: the caller opens ``next`` / ``previous`` and gets a new session.
@MainActor
@Observable
public final class ReaderSession {
  public let context: ReaderPagingContext<String>
  public private(set) var article: ReaderArticle?
  public private(set) var textSize: Double = 1.0
  /// `true` after ``open()`` found no item for ``context``'s current id.
  public private(set) var isMissing = false
  /// A write failed; the shown state is re-read from the library, so it never claims a change
  /// that was not stored. The view shows an alert and resets this.
  public var actionFailed = false

  @ObservationIgnored private let library: any ReaderLibrary
  @ObservationIgnored private let readState: any ReaderReadStateWriting
  @ObservationIgnored private let titles: ReaderControl.Titles
  @ObservationIgnored private let clock: () -> Date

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

  /// Loads the article and text size, then marks an unread article read (story 74).
  public func open() async {
    textSize = (try? library.storedTextSize()) ?? 1.0
    reload()
    isMissing = article == nil
    guard let document, document.marksReadOnOpen else { return }
    await writeRead(true)
  }

  public func toggleRead() async {
    guard let article else { return }
    await writeRead(!article.isRead)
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

  public var document: ReaderRenderedDocument? {
    article.map { ReaderDocumentBuilder.build(article: $0, textSize: textSize) }
  }

  public var controls: [ReaderControl] { document?.controls ?? [] }
  public var headerHTML: String { document.map { ReaderHeaderRenderer.html($0.header) } ?? "" }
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

  private func reload() {
    do {
      article = try library.article(id: itemID)
    } catch {
      actionFailed = true
    }
  }
}
