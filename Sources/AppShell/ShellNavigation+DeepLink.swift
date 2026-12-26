import PulseDeepLink

#if canImport(Foundation)
import Foundation
#endif

/// Deep links into the shell (AUR-56). A Today widget card opens its article: the window switches
/// to Today (keeping Today's stack and every other tab's) and shows the article over it until it is
/// dismissed. A link that arrives while one is open replaces it.
extension ShellNavigation {
  /// Opens `url` if it is a Pulse deep link; returns false (and changes nothing) otherwise.
  @discardableResult
  public func handle(_ url: URL) -> Bool {
    guard let link = ArticleDeepLink(url: url) else { return false }
    openArticle(link)
    return true
  }

  public func openArticle(_ link: ArticleDeepLink) {
    selectedTab = .today
    openedArticle = link
  }

  /// The article view closed (swipe down, Done, Escape).
  public func dismissArticle() {
    openedArticle = nil
  }
}
