import Foundation
import PulseDeepLink
import Testing
@testable import AppShell

/// AUR-56: a widget tap opens its article over the shell, on Today.
@MainActor
struct ShellDeepLinkTests {
  @Test(arguments: [ShellPlatform.phone, .pad, .mac])
  func anArticleLinkSwitchesToTodayAndOpensTheArticle(platform: ShellPlatform) {
    let navigation = ShellNavigation(selection: .saved, platform: platform)
    let link = ArticleDeepLink(itemID: "item", feedID: "feed")
    #expect(navigation.handle(link.url))
    #expect(navigation.selectedTab == .today)
    #expect(navigation.openedArticle == link)
  }

  @Test func otherTabsKeepTheirStacks() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    let saved = navigation.path(for: .saved)
    navigation.handle(ArticleDeepLink(itemID: "item").url)
    #expect(navigation.path(for: .saved) == saved)
    navigation.selectedTab = .saved
    #expect(navigation.selection == .starred)
  }

  @Test func aForeignURLChangesNothing() throws {
    let navigation = ShellNavigation(selection: .saved, platform: .phone)
    #expect(!navigation.handle(try #require(URL(string: "https://example.com/article?item=x"))))
    #expect(navigation.selectedTab == .saved)
    #expect(navigation.openedArticle == nil)
  }

  @Test func aNewLinkReplacesTheOpenArticleAndDismissClearsIt() {
    let navigation = ShellNavigation(platform: .mac)
    navigation.handle(ArticleDeepLink(itemID: "a").url)
    navigation.handle(ArticleDeepLink(itemID: "b").url)
    #expect(navigation.openedArticle?.itemID == "b")
    navigation.dismissArticle()
    #expect(navigation.openedArticle == nil)
  }
}
