import Testing
@testable import AppShell

/// AUR-49: a feed opened from a Following grid sits on the Following stack, over its grid, in
/// both layouts, and falls back to the grid when the feed goes away.
@MainActor
struct ShellFeedDestinationTests {
  private let feed = ShellDestination.feed(id: "https://a.example/feed")

  @Test func aFeedBelongsToFollowingWithItsOwnIdentifiers() {
    #expect(feed.tab == .following)
    #expect(feed.accessibilityID == "shell.destination.feed.https://a.example/feed")
    #expect(feed.title(folders: []) == "Feed")
    #expect(!feed.isSidebarRow)
    #expect(feed.owningRow == .following)
    #expect(ShellSidebar.row(for: feed) == .following)
  }

  @Test func onIPhoneAFeedPushesOverItsGrid() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "tech"), feed], for: .following)
    #expect(nav.selection == feed)
    nav.setPath([.folder(id: "tech")], for: .following)
    #expect(nav.selection == .folder(id: "tech"))
  }

  @Test func inTheSplitViewTheMiddleColumnPushesAboveItsRow() {
    let nav = ShellNavigation(platform: .pad)
    nav.sidebarSelection = .folder(id: "tech")
    #expect(nav.splitPath == [])
    nav.splitPath = [feed]
    #expect(nav.path(for: .following) == [.folder(id: "tech"), feed])
    #expect(nav.splitDestination == .folder(id: "tech"))
    #expect(nav.sidebarSelection == .folder(id: "tech"))
    nav.splitPath = []
    #expect(nav.path(for: .following) == [.folder(id: "tech")])
  }

  @Test func aBareRootEchoingAnEmptySplitPathStaysBare() {
    let nav = ShellNavigation(platform: .pad)
    nav.splitPath = []
    #expect(nav.path(for: .today) == [])
    #expect(nav.selectedTab == .today)
  }

  /// Opening a feed from the bare All Following root (never pushed) keeps All Following as the row.
  @Test func aFeedOverTheBareFollowingRootKeepsAllFollowingAsTheRow() {
    let nav = ShellNavigation(platform: .pad)
    nav.selectedTab = .following
    nav.splitPath = [feed]
    #expect(nav.path(for: .following) == [.following, feed])
    #expect(nav.sidebarSelection == .following)
  }

  @Test func aFeedThatIsGoneFallsBackToItsGrid() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.following, feed], for: .following)
    nav.feedsDidChange(ids: ["https://a.example/feed"])
    #expect(nav.path(for: .following) == [.following, feed])
    nav.feedsDidChange(ids: [])
    #expect(nav.path(for: .following) == [.following])
  }

  /// B2: "navigate to" a feed puts it over its row, never as a column root.
  @Test func selectingAFeedOnThePadPutsItOverAllFollowing() {
    let nav = ShellNavigation(platform: .pad)
    nav.selection = feed
    #expect(nav.selectedTab == .following)
    #expect(nav.path(for: .following) == [.following, feed])
    #expect(nav.splitDestination == .following)
    #expect(nav.sidebarSelection == .following)
    #expect(nav.splitPath == [feed])
    nav.splitPath = []
    #expect(nav.path(for: .following) == [.following])
  }

  @Test func selectingAFeedOnThePhonePushesItOverAllFollowing() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = feed
    #expect(nav.path(for: .following) == [.following, feed])
    #expect(nav.selection == feed)
    nav.setPath([.following], for: .following)
    #expect(nav.selection == .following)
  }

  @Test func aFeedAsTheSidebarSelectionGoesOverItsRow() {
    let nav = ShellNavigation(platform: .pad)
    nav.sidebarSelection = .folder(id: "tech")
    nav.sidebarSelection = feed
    #expect(nav.path(for: .following) == [.following, feed])
    #expect(nav.sidebarSelection == .following)
  }

  @Test func everyRowIsASidebarRowAndOnlyTheFeedIsPushedOnly() {
    let rows: [ShellDestination] = [.today, .following, .folder(id: "f"), .saved, .starred, .readLater, .settings]
    #expect(rows.allSatisfy { $0.isSidebarRow && $0.owningRow == $0 })
    #expect(ShellSidebar.row(for: .saved) == .starred)
  }
}
