import Foundation
import Testing
@testable import ReaderPresentation

/// AUR-50: the reader screen's behaviour behind its controls. Fakes stand in for the library
/// (articles, star/save, text size) and for the read-state writer (LibraryMutations, AUR-55).
@MainActor
@Suite("Reader session (AUR-50)")
struct ReaderSessionTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  func session(
    _ library: FakeReaderLibrary, readState: any ReaderReadStateWriting = FakeReadStateWriter(),
    ids: [String] = ["a", "b", "c"], open: String = "b", source: ReaderPagingSource = .starred
  ) -> ReaderSession {
    let context = ReaderPagingContext(source: source, orderedItemIDs: ids, openedItemID: open)!
    return ReaderSession(context: context, library: library, readState: readState, clock: { self.now })
  }

  @Test func openingAnUnreadArticleMarksItReadThroughTheReadStateWriter() async {
    let library = FakeReaderLibrary(["b": .fixture()])
    let readState = FakeReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    #expect(readState.writes == [.init(read: true, itemID: "b", at: now)])
    #expect(reader.article?.isRead == true)
    #expect(reader.toggleReadTitle == "Mark as Unread")
  }

  @Test func openingAReadArticleWritesNothing() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let readState = FakeReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    #expect(readState.writes.isEmpty)
  }

  @Test func readUnreadToggleGoesThroughTheReadStateWriterOnly() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let readState = FakeReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    await reader.toggleRead()
    #expect(readState.writes == [.init(read: false, itemID: "b", at: now)])
    #expect(reader.article?.isRead == false)
    #expect(library.writes.isEmpty)
    await reader.toggleRead()
    #expect(readState.writes.last == .init(read: true, itemID: "b", at: now))
  }

  @Test func starAndSaveAreIndependentToggles() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let reader = session(library)
    await reader.open()
    reader.toggleStar()
    #expect(reader.article?.isStarred == true)
    #expect(reader.article?.isSavedForLater == false)
    reader.toggleSave()
    #expect(reader.article?.isStarred == true)
    #expect(reader.article?.isSavedForLater == true)
    reader.toggleStar()
    #expect(reader.article?.isStarred == false)
    #expect(reader.article?.isSavedForLater == true)
    #expect(library.writes == [.starred(true, "b", now), .saved(true, "b", now), .starred(false, "b", now)])
    #expect(reader.starTitle == "Star")
    #expect(reader.saveTitle == "Remove from Saved for Later")
  }

  @Test func textSizeStepsAreClampedAndPersisted() async {
    let library = FakeReaderLibrary(["b": .fixture()], textSize: 2.95)
    let reader = session(library)
    await reader.open()
    #expect(reader.textSize == 2.95)
    reader.adjustTextSize(by: 1)
    #expect(reader.textSize == 3.0)
    #expect(!reader.canIncreaseTextSize)
    reader.adjustTextSize(by: -2)
    #expect(reader.textSize == 2.8)
    #expect(library.textSize == 2.8)
    #expect(library.writes.last == .textSize(2.8))
  }

  @Test func shareAndOpenOriginalUseTheItemLinkAndHideWithoutAWebLink() async {
    let library = FakeReaderLibrary([
      "a": .fixture(link: URL(string: "https://example.com/a")),
      "b": .fixture(link: URL(string: "mailto:x@example.com")),
    ])
    let withLink = session(library, open: "a")
    await withLink.open()
    #expect(withLink.shareURL == URL(string: "https://example.com/a"))
    #expect(withLink.openOriginal(on: .iOS) == .safariViewController(URL(string: "https://example.com/a")!))
    #expect(withLink.openOriginal(on: .macOS) == .defaultBrowser(URL(string: "https://example.com/a")!))
    #expect(withLink.controls.contains(.share) && withLink.controls.contains(.openOriginal))

    let noWebLink = session(library, open: "b")
    await noWebLink.open()
    #expect(noWebLink.shareURL == nil)
    #expect(noWebLink.openOriginal(on: .iOS) == nil)
    #expect(!noWebLink.controls.contains(.share))
    #expect(noWebLink.controls.contains(.star) && noWebLink.controls.contains(.toggleRead))
  }

  @Test func swipeNextAndPreviousFollowTheSourceListAndStopAtItsEdges() async {
    let library = FakeReaderLibrary(["a": .fixture(), "b": .fixture(), "c": .fixture()])
    let middle = session(library, open: "b")
    #expect(middle.next?.currentItemID == "c")
    #expect(middle.previous?.currentItemID == "a")
    #expect(middle.next?.source == .starred)
    #expect(middle.context(after: .next) == middle.next)
    #expect(middle.context(after: .previous) == middle.previous)
    #expect(session(library, open: "c").next == nil)
    #expect(session(library, open: "a").previous == nil)
  }

  @Test func theBodyIsTheFeedHTMLOrSummaryUnderTheHeader() async {
    let library = FakeReaderLibrary([
      "a": .fixture(contentHTML: "<p>Full</p>"), "b": .fixture(contentHTML: nil, summary: "Summary"),
    ])
    let full = session(library, open: "a")
    await full.open()
    #expect(full.bodyHTML == "<p>Full</p>")
    #expect(full.header.map { ReaderHeaderRenderer.html($0) }?.contains("reader-title") == true)
    let summary = session(library, open: "b")
    await summary.open()
    #expect(summary.bodyHTML == "Summary")
  }

  @Test func aMissingArticleShowsNothingAndWritesNothing() async {
    let library = FakeReaderLibrary([:])
    let readState = FakeReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    #expect(reader.article == nil)
    #expect(reader.loadState == .missing)
    await reader.toggleRead()
    reader.toggleStar()
    #expect(readState.writes.isEmpty && library.writes.isEmpty)
  }

  @Test func aFailedWriteIsReportedAndTheShownStateStaysTheStoredState() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    library.failWrites = true
    let readState = FakeReadStateWriter(library: library)
    readState.fail = true
    let reader = session(library, readState: readState)
    await reader.open()
    reader.toggleStar()
    #expect(reader.actionFailed)
    #expect(reader.article?.isStarred == false)
    reader.actionFailed = false
    await reader.toggleRead()
    #expect(reader.actionFailed)
    #expect(reader.article?.isRead == true)
  }

  // MARK: Review round 1

  @Test func aFailedFetchIsLoadFailedNotMissingAndTryAgainReloads() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    library.failReads = true
    let readState = FakeReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    #expect(reader.loadState == .loading)
    await reader.open()
    #expect(reader.loadState == .loadFailed)
    #expect(reader.article == nil)
    #expect(!reader.actionFailed)
    #expect(readState.writes.isEmpty)

    library.failReads = false
    await reader.open()  // Try Again
    #expect(reader.loadState == .loaded)
    #expect(reader.article != nil)
  }

  @Test func aLoadedArticleIsLoadedAndAMissingOneIsMissing() async {
    let reader = session(FakeReaderLibrary(["b": .fixture(isRead: true)]))
    await reader.open()
    #expect(reader.loadState == .loaded)
    let missing = session(FakeReaderLibrary([:]))
    await missing.open()
    #expect(missing.loadState == .missing)
  }

  @Test func rapidReadTogglesAlternateInsteadOfRepeatingTheStaleState() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let readState = SuspendingReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    let first = Task { await reader.toggleRead() }
    await readState.waitUntilWriteStarts()
    let second = Task { await reader.toggleRead() }
    // Let the second tap reach its write (or queue behind the first).
    for _ in 0..<20 { await Task.yield() }
    readState.finishWrites()
    await first.value
    await second.value
    #expect(readState.writes == [false, true])
    #expect(reader.article?.isRead == true)
  }

  @Test func markingUnreadWhileOpeningSupersedesTheAutomaticMarkRead() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: false)])
    let readState = SuspendingReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    let opening = Task { await reader.open() }
    await readState.waitUntilWriteStarts()
    #expect(readState.writes == [true])
    // Shown unread while the automatic mark is in flight: the tap means "mark read"? No: the
    // user sees "Mark as Read" only if unread; here the tap is a toggle of the shown state.
    // Two taps return to unread, which the automatic mark must not undo.
    let t1 = Task { await reader.toggleRead() }
    for _ in 0..<20 { await Task.yield() }
    let t2 = Task { await reader.toggleRead() }
    for _ in 0..<20 { await Task.yield() }
    readState.finishWrites()
    await opening.value
    await t1.value
    await t2.value
    #expect(reader.article?.isRead == false)
    #expect(readState.writes.last == false)
  }

  @Test func aFourthReadToggleWhileTheThirdWriteIsInFlightIsNotDropped() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let readState = SuspendingReadStateWriter(library: library)
    let reader = session(library, readState: readState)
    await reader.open()
    // Taps 1-3 queue while write 1 is held: false -> true -> false.
    let first = Task { await reader.toggleRead() }
    await readState.waitUntilWriteStarts()
    let second = Task { await reader.toggleRead() }
    for _ in 0..<20 { await Task.yield() }
    let third = Task { await reader.toggleRead() }
    for _ in 0..<20 { await Task.yield() }
    // Let writes 1 and 2 finish, so write 3 is in flight.
    readState.releaseNextWrite()
    await readState.waitUntilWrites(2)
    readState.releaseNextWrite()
    await readState.waitUntilWrites(3)
    let fourth = Task { await reader.toggleRead() }
    for _ in 0..<20 { await Task.yield() }
    readState.finishWrites()
    await first.value
    await second.value
    await third.value
    await fourth.value
    #expect(readState.writes == [false, true, false, true])
    #expect(reader.article?.isRead == true)
  }

  @Test func aWriteAfterTheOpenItemWasDeletedShowsItMissing() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)])
    let reader = session(library)
    await reader.open()
    #expect(reader.loadState == .loaded)
    library.articles["b"] = nil
    reader.toggleStar()
    #expect(reader.loadState == .missing)
    #expect(reader.article == nil)
  }

  @Test func textSizeAtTheBoundsIsNotWrittenAgain() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)], textSize: 3.0)
    let reader = session(library)
    await reader.open()
    reader.adjustTextSize(by: 1)
    #expect(reader.textSize == 3.0)
    #expect(library.writes.isEmpty)

    let small = FakeReaderLibrary(["b": .fixture(isRead: true)], textSize: 0.5)
    let smallest = session(small)
    await smallest.open()
    smallest.adjustTextSize(by: -1)
    #expect(smallest.textSize == 0.5)
    #expect(small.writes.isEmpty)
  }

  @Test func aFailedTextSizeWriteIsReportedAndKeepsTheShownSize() async {
    let library = FakeReaderLibrary(["b": .fixture(isRead: true)], textSize: 1.0)
    let reader = session(library)
    await reader.open()
    library.failWrites = true
    reader.adjustTextSize(by: 1)
    #expect(reader.actionFailed)
    #expect(reader.textSize == 1.0)
    #expect(library.textSize == 1.0)
  }

  @Test func theHeaderAndControlsMatchTheRenderedDocument() async throws {
    let library = FakeReaderLibrary(["b": .fixture()])
    let reader = session(library)
    await reader.open()
    let article = try #require(reader.article)
    let document = ReaderDocumentBuilder.build(article: article, textSize: reader.textSize)
    #expect(reader.header == document.header)
    #expect(reader.controls == document.controls)
  }

  @Test("a drag pages only when it's long and mostly horizontal; leftward is next")
  func swipeClassification() {
    #expect(ReaderSwipe(dx: -80, dy: 10) == .next)
    #expect(ReaderSwipe(dx: 80, dy: -10) == .previous)
    #expect(ReaderSwipe(dx: -59, dy: 0) == nil)
    // Exactly the minimum distance pages (M01).
    #expect(ReaderSwipe(dx: -ReaderSwipe.minimumDistance, dy: 0) == .next)
    #expect(ReaderSwipe(dx: ReaderSwipe.minimumDistance, dy: 0) == .previous)
    #expect(ReaderSwipe(dx: -ReaderSwipe.minimumDistance + 0.5, dy: 0) == nil)
    #expect(ReaderSwipe(dx: -100, dy: 60) == nil)
    #expect(ReaderSwipe(dx: 0, dy: -300) == nil)
    #expect(ReaderSwipe(dx: 120, dy: 60) == .previous)
  }
}

extension ReaderArticle {
  static func fixture(
    isRead: Bool = false, isStarred: Bool = false, isSaved: Bool = false,
    link: URL? = URL(string: "https://example.com/post"), contentHTML: String? = "<p>Body</p>",
    summary: String? = nil
  ) -> ReaderArticle {
    ReaderArticle(
      title: "Title", author: "Author", sourceName: "Source", published: nil, link: link,
      contentHTML: contentHTML, summary: summary, isRead: isRead, isStarred: isStarred, isSavedForLater: isSaved)
  }
}

struct FakeWriteFailure: Error {}

@MainActor
final class FakeReaderLibrary: ReaderLibrary {
  enum Write: Equatable {
    case starred(Bool, String, Date)
    case saved(Bool, String, Date)
    case textSize(Double)
  }

  var articles: [String: ReaderArticle]
  var textSize: Double
  var writes: [Write] = []
  var failWrites = false
  var failReads = false

  init(_ articles: [String: ReaderArticle], textSize: Double = 1.0) {
    self.articles = articles
    self.textSize = textSize
  }

  func article(id: String) throws -> ReaderArticle? {
    if failReads { throw FakeWriteFailure() }
    return articles[id]
  }
  func storedTextSize() throws -> Double { textSize }

  func setTextSize(_ size: Double) throws {
    if failWrites { throw FakeWriteFailure() }
    textSize = size
    writes.append(.textSize(size))
  }

  func setStarred(_ starred: Bool, itemID: String, at date: Date) throws {
    if failWrites { throw FakeWriteFailure() }
    articles[itemID]?.isStarred = starred
    writes.append(.starred(starred, itemID, date))
  }

  func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) throws {
    if failWrites { throw FakeWriteFailure() }
    articles[itemID]?.isSavedForLater = saved
    writes.append(.saved(saved, itemID, date))
  }
}

@MainActor
final class FakeReadStateWriter: ReaderReadStateWriting {
  struct Write: Equatable {
    var read: Bool
    var itemID: String
    var at: Date
  }

  weak var library: FakeReaderLibrary?
  var writes: [Write] = []
  var fail = false

  init(library: FakeReaderLibrary? = nil) { self.library = library }

  func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    if fail { throw FakeWriteFailure() }
    library?.articles[itemID]?.isRead = read
    writes.append(Write(read: read, itemID: itemID, at: date))
  }
}

/// A read-state writer whose writes suspend until the test lets them finish, to interleave taps.
@MainActor
final class SuspendingReadStateWriter: ReaderReadStateWriting {
  weak var library: FakeReaderLibrary?
  var writes: [Bool] = []
  private var held: [CheckedContinuation<Void, Never>] = []
  private var startWaiters: [CheckedContinuation<Void, Never>] = []
  private var released = false

  init(library: FakeReaderLibrary?) { self.library = library }

  func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    writes.append(read)
    startWaiters.forEach { $0.resume() }
    startWaiters = []
    if !released {
      await withCheckedContinuation { held.append($0) }
    }
    library?.articles[itemID]?.isRead = read
  }

  func waitUntilWriteStarts() async {
    if !writes.isEmpty { return }
    await withCheckedContinuation { startWaiters.append($0) }
  }

  /// Lets the oldest held write finish; later writes still wait until ``finishWrites()``.
  func releaseNextWrite() {
    guard !held.isEmpty else { return }
    held.removeFirst().resume()
  }

  func waitUntilWrites(_ count: Int) async {
    for _ in 0..<10_000 where writes.count < count { await Task.yield() }
  }

  func finishWrites() {
    released = true
    held.forEach { $0.resume() }
    held = []
  }
}
