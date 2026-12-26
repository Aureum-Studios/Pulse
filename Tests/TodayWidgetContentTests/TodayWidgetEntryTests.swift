import Foundation
import PulseDeepLink
import Testing
import TodayWidgetContent
import WidgetBridge

/// AUR-56: what each Today widget size shows, composed from the app-group snapshot.
struct TodayWidgetEntryTests {
  static let container = URL(fileURLWithPath: "/group", isDirectory: true)
  static func local(_ name: String) -> URL? { FileThumbnailStore.fileURL(named: name, inContainer: container) }

  static func card(_ n: Int, thumbnail: String? = nil, title: String? = nil) -> TodayWidgetCard {
    TodayWidgetCard(
      itemID: "i\(n)", feedID: "f\(n)", title: title ?? "Title \(n)", source: "Source \(n)",
      thumbnailFileName: thumbnail, date: Date(timeIntervalSince1970: TimeInterval(1_000 - n)))
  }

  static func snapshot(hero: Bool = true, cards: Int = 5) -> TodayWidgetSnapshot {
    TodayWidgetSnapshot(
      generatedAt: Date(timeIntervalSince1970: 5_000), hero: hero ? card(0, thumbnail: "h.jpg") : nil,
      cards: (1...max(1, cards)).prefix(cards).map { card($0) })
  }

  static func articles(_ entry: TodayWidgetEntry) -> (TodayWidgetRow, [TodayWidgetRow])? {
    if case .articles(let hero, let rows) = entry.content { (hero, rows) } else { nil }
  }

  @Test(arguments: [
    (TodayWidgetFamily.small, 0), (.medium, 2), (.large, 5),
  ])
  func eachSizeShowsTheHeroAndItsRowCount(family: TodayWidgetFamily, rows: Int) throws {
    let entry = TodayWidgetEntry(snapshot: Self.snapshot(), family: family, thumbnailURL: Self.local)
    let (hero, shown) = try #require(Self.articles(entry))
    #expect(hero.itemID == "i0")
    #expect(shown.map(\.itemID) == Array(["i1", "i2", "i3", "i4", "i5"].prefix(rows)))
    #expect(entry.widgetURL == hero.url)
    #expect(entry.date == Date(timeIntervalSince1970: 5_000))
  }

  @Test func fewerCardsThanTheLimitShowsWhatThereIs() throws {
    let entry = TodayWidgetEntry(snapshot: Self.snapshot(cards: 1), family: .large, thumbnailURL: Self.local)
    #expect(try #require(Self.articles(entry)).1.map(\.itemID) == ["i1"])
  }

  @Test func withoutAHeroTheFirstCardLeads() throws {
    let entry = TodayWidgetEntry(snapshot: Self.snapshot(hero: false, cards: 3), family: .medium, thumbnailURL: Self.local)
    let (hero, rows) = try #require(Self.articles(entry))
    #expect(hero.itemID == "i1")
    #expect(rows.map(\.itemID) == ["i2", "i3"])
  }

  @Test func aHeroRepeatedInTheCardsIsShownOnce() throws {
    var snapshot = Self.snapshot(cards: 2)
    snapshot.cards.insert(Self.card(0), at: 0)
    let (_, rows) = try #require(Self.articles(TodayWidgetEntry(snapshot: snapshot, family: .large, thumbnailURL: Self.local)))
    #expect(rows.map(\.itemID) == ["i1", "i2"])
  }

  @Test func everyRowDeepLinksToItsArticle() throws {
    let (hero, rows) = try #require(Self.articles(TodayWidgetEntry(snapshot: Self.snapshot(), family: .large, thumbnailURL: Self.local)))
    for row in [hero] + rows {
      #expect(ArticleDeepLink(url: row.url) == ArticleDeepLink(itemID: row.itemID, feedID: row.feedID))
    }
  }

  @Test func thumbnailsAreLocalAppGroupFiles() throws {
    let (hero, rows) = try #require(Self.articles(TodayWidgetEntry(snapshot: Self.snapshot(), family: .medium, thumbnailURL: Self.local)))
    #expect(hero.thumbnailURL == URL(fileURLWithPath: "/group/Thumbnails/h.jpg"))
    #expect(rows.allSatisfy { $0.thumbnailURL == nil })
  }

  /// The widget never fetches: a resolver that hands back a remote URL is ignored.
  @Test func aRemoteThumbnailURLIsNeverUsed() throws {
    let remote: (String) -> URL? = { URL(string: "https://cdn.example/\($0)") }
    let (hero, _) = try #require(Self.articles(TodayWidgetEntry(snapshot: Self.snapshot(), family: .small, thumbnailURL: remote)))
    #expect(hero.thumbnailURL == nil)
  }

  @Test(arguments: ["../secret.jpg", "a/b.jpg", "..", ""])
  func anUnsafeThumbnailNameIsNeverResolved(name: String) throws {
    var asked: [String] = []
    var snapshot = Self.snapshot()
    snapshot.hero?.thumbnailFileName = name
    let entry = TodayWidgetEntry(snapshot: snapshot, family: .small) { asked.append($0); return URL(fileURLWithPath: "/x") }
    #expect(try #require(Self.articles(entry)).0.thumbnailURL == nil)
    #expect(asked.isEmpty)
  }

  @Test func aMissingThumbnailFileIsTextOnly() throws {
    let (hero, _) = try #require(Self.articles(TodayWidgetEntry(snapshot: Self.snapshot(), family: .small) { _ in nil }))
    #expect(hero.thumbnailURL == nil)
  }

  @Test func aBlankTitleShowsUntitled() throws {
    let snapshot = TodayWidgetSnapshot(generatedAt: .init(), hero: Self.card(0, title: "  "), cards: [])
    let (hero, _) = try #require(Self.articles(TodayWidgetEntry(snapshot: snapshot, family: .small, thumbnailURL: Self.local)))
    #expect(hero.title == TodayWidgetCopy.untitled)
  }

  @Test func noSnapshotSaysStoriesAppearAfterARefresh() {
    let now = Date(timeIntervalSince1970: 42)
    let entry = TodayWidgetEntry(snapshot: nil, family: .large, now: now, thumbnailURL: Self.local)
    #expect(entry.content == .empty(message: TodayWidgetCopy.noSnapshot))
    #expect(entry.date == now)
    #expect(entry.widgetURL == nil)
  }

  @Test func anotherSnapshotVersionIsTreatedAsNoSnapshot() {
    var snapshot = Self.snapshot()
    snapshot.version = TodayWidgetSnapshot.currentVersion + 1
    #expect(TodayWidgetEntry(snapshot: snapshot, family: .small, thumbnailURL: Self.local).content == .empty(message: TodayWidgetCopy.noSnapshot))
  }

  @Test(arguments: TodayWidgetEmptyState.allCases)
  func anEmptyTodaySaysWhy(state: TodayWidgetEmptyState) {
    let snapshot = TodayWidgetSnapshot(generatedAt: .init(), hero: nil, cards: [], emptyState: state)
    let entry = TodayWidgetEntry(snapshot: snapshot, family: .medium, thumbnailURL: Self.local)
    #expect(entry.content == .empty(message: TodayWidgetCopy.message(for: state)))
  }

  @Test func anEmptySnapshotWithoutAReasonSaysNoStories() {
    let snapshot = TodayWidgetSnapshot(generatedAt: .init(), hero: nil, cards: [])
    #expect(TodayWidgetEntry(snapshot: snapshot, family: .medium, thumbnailURL: Self.local).content == .empty(message: TodayWidgetCopy.message(for: .noItems)))
  }

  /// Product rule: Pulse never asks the user to restart or relaunch.
  @Test func copyNeverAsksToRestartOrRelaunch() {
    for message in TodayWidgetCopy.allMessages {
      for word in ["relaunch", "restart", "quit", "reopen", "reinstall", "close"] {
        #expect(!message.lowercased().contains(word), "\(message)")
      }
    }
  }

  @Test(arguments: TodayWidgetFamily.allCases)
  func sampleContentFillsEverySizeAndIsMarkedSample(family: TodayWidgetFamily) throws {
    let entry = TodayWidgetEntry.sample(family: family)
    let (_, rows) = try #require(Self.articles(entry))
    #expect(rows.count == family.rowLimit)
    #expect(entry.isSample)
    #expect(!TodayWidgetEntry(snapshot: Self.snapshot(), family: family, thumbnailURL: Self.local).isSample)
  }

  @Test func withoutAHeroDuplicateCardsDoNotRepeatThePromotedHero() throws {
    let dup = Self.card(1)
    let snapshot = TodayWidgetSnapshot(generatedAt: .init(), hero: nil, cards: [dup, dup, Self.card(2)])
    let (hero, rows) = try #require(Self.articles(TodayWidgetEntry(snapshot: snapshot, family: .large, thumbnailURL: Self.local)))
    #expect(hero.itemID == "i1")
    #expect(rows.map(\.itemID) == ["i2"])
  }

  @Test func duplicateItemIDsInsideTheCardsAreShownOnce() throws {
    let snapshot = TodayWidgetSnapshot(
      generatedAt: .init(), hero: Self.card(0), cards: [Self.card(1), Self.card(1), Self.card(2)])
    let (_, rows) = try #require(Self.articles(TodayWidgetEntry(snapshot: snapshot, family: .large, thumbnailURL: Self.local)))
    #expect(rows.map(\.itemID) == ["i1", "i2"])
  }

  @Test func aRealCardWhoseFeedIDIsSampleIsNotSampleContent() throws {
    var card = Self.card(0)
    card.feedID = "sample"
    let snapshot = TodayWidgetSnapshot(generatedAt: .init(), hero: card, cards: [])
    let entry = TodayWidgetEntry(snapshot: snapshot, family: .small, thumbnailURL: Self.local)
    #expect(!entry.isSample)
    #expect(TodayWidgetEntry.sample(family: .small).isSample)
  }
}
