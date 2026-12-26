import AppShell
import Foundation
import PulseDeepLink
import Testing
import TodayWidgetContent
import WidgetBridge

/// AUR-56 tracer bullet: the whole widget tap path in plain logic. A WidgetBridge snapshot becomes
/// a Today widget entry, a card's link is a Pulse deep-link URL, and that URL, handed to the app's
/// router (`ShellNavigation`), opens that article on Today.
@MainActor
struct TracerBulletTests {
  @Test func snapshotCardTapOpensThatArticleInTheAppRouter() throws {
    let snapshot = TodayWidgetSnapshot(
      generatedAt: Date(timeIntervalSince1970: 1_000),
      hero: TodayWidgetCard(itemID: "item-hero", feedID: "https://a.example/feed", title: "Hero", date: .init(timeIntervalSince1970: 900)),
      cards: [
        TodayWidgetCard(itemID: "item 2/é?&=", feedID: "https://b.example/feed", title: "Two", date: .init(timeIntervalSince1970: 800))
      ])

    let entry = TodayWidgetEntry(snapshot: snapshot, family: .medium, thumbnailURL: { _ in nil })
    guard case .articles(let hero, let rows) = entry.content else {
      Issue.record("expected articles, got \(entry.content)")
      return
    }
    #expect(hero.title == "Hero")
    let tapped = try #require(rows.first)
    #expect(tapped.itemID == "item 2/é?&=")

    let navigation = ShellNavigation(selection: .following, platform: .phone)
    #expect(navigation.handle(tapped.url))
    #expect(navigation.selectedTab == .today)
    #expect(navigation.openedArticle == ArticleDeepLink(itemID: "item 2/é?&=", feedID: "https://b.example/feed"))
  }
}
