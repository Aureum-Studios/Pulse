import Testing
@testable import AppShell

/// Reviewer r2 kill tests (AUR-47 B6), adapted to the PQ1/PQ2 API: each pins a behaviour a
/// mutant of `ShellNavigation` / `ShellSidebar` used to get away with.
@MainActor
struct ReviewerKillTests47r2Tests {
  // MARK: setPath rejects the whole path, for every tab (N11, N13)

  /// N11: checking only the top entry would accept a foreign entry lower down.
  @Test func n11_aForeignEntryBelowTheTopRejectsThePath() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.settings, .folder(id: "a")], for: .following)
    #expect(nav.path(for: .following) == [])
    #expect(nav.selectedTab == .today)
  }

  /// N13: one entry from the tab isn't enough; every entry must be.
  @Test func n13_oneEntryFromTheTabDoesNotAdmitTheRest() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "a"), .settings], for: .following)
    #expect(nav.path(for: .following) == [])
    #expect(nav.selectedTab == .today)
  }

  /// The rule holds for the selected tab too: its stack stays as it was.
  @Test func aMixedPathForTheSelectedTabLeavesItsStackAlone() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .folder(id: "a")
    nav.setPath([.folder(id: "a"), .starred], for: .following)
    #expect(nav.path(for: .following) == [.folder(id: "a")])
    nav.setPath([.starred, .folder(id: "a")], for: .following)
    #expect(nav.path(for: .following) == [.folder(id: "a")])
  }

  // MARK: foldersDidChange cuts at the first missing folder (N19)

  @Test func n19_theStackIsCutAtTheFirstMissingFolderNotTheLast() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "gone1"), .folder(id: "a"), .folder(id: "gone2")], for: .following)
    nav.foldersDidChange(ids: ["a"])
    #expect(nav.path(for: .following) == [])
    #expect(nav.selection == .following)
  }

  // MARK: identical names fall back to id (S10, S11)

  /// Identical names (not just case variants) so `localizedStandardCompare` ties and only the id
  /// decides, whatever order the folders arrive in.
  @Test func s10_s11_identicalNamesAreOrderedById() {
    let one = ShellFolder(id: "1", name: "News", sortOrder: 0)
    let two = ShellFolder(id: "2", name: "News", sortOrder: 0)
    for input in [[two, one], [one, two]] {
      #expect(ShellSidebar.items(for: .following, folders: input) == [.following, .folder(id: "1"), .folder(id: "2")])
    }
  }

  // MARK: O13: a hidden tab writing back its unchanged path doesn't take over

  @Test func o13_aHiddenTabsUnchangedPathDoesNotSwitchTabs() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .folder(id: "a")
    nav.setPath([], for: .saved)
    #expect(nav.selectedTab == .following)
    nav.setPath([.readLater], for: .saved)
    nav.selectedTab = .today
    nav.setPath([.readLater], for: .saved)
    #expect(nav.selectedTab == .today)
    #expect(nav.path(for: .saved) == [.readLater])
  }

  // MARK: O15: iPad Saved root, picking Starred

  /// The Saved root shows Starred in the sidebar; clicking Starred must push it, so going compact
  /// shows Starred, not the Saved list.
  @Test func o15_clickingStarredUnderTheSavedRootPushesIt() {
    let nav = ShellNavigation(platform: .pad)
    nav.selectedTab = .saved
    #expect(nav.sidebarSelection == .starred)
    nav.sidebarSelection = .starred
    #expect(nav.path(for: .saved) == [.starred])
    #expect(nav.selection == .starred)
    #expect(nav.splitDestination == .starred)
  }
}
