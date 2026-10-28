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
    _ library: FakeReaderLibrary, readState: FakeReadStateWriter = FakeReadStateWriter(),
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
    #expect(full.headerHTML.contains("reader-title"))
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
    #expect(reader.isMissing)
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

  @Test("a drag pages only when it's long and mostly horizontal; leftward is next")
  func swipeClassification() {
    #expect(ReaderSwipe(dx: -80, dy: 10) == .next)
    #expect(ReaderSwipe(dx: 80, dy: -10) == .previous)
    #expect(ReaderSwipe(dx: -59, dy: 0) == nil)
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

  init(_ articles: [String: ReaderArticle], textSize: Double = 1.0) {
    self.articles = articles
    self.textSize = textSize
  }

  func article(id: String) throws -> ReaderArticle? { articles[id] }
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
