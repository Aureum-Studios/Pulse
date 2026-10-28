import Testing
@testable import AppShell

/// Osniel's AUR-47 product decisions. PQ1: the Mac sidebar has no Settings row (⌘, opens the
/// Settings window); iPad keeps it. PQ2: the iPhone Following root lists All Following and the
/// folders, like the Saved root lists Starred and Read Later.
struct ShellSidebarPlatformTests {
  private let folders = [ShellFolder(id: "a", name: "News", sortOrder: 0)]

  @Test func macSidebarHasNoSettingsRow() {
    let sections = ShellSidebar.sections(folders: folders, platform: .mac)
    #expect(sections.map(\.tab) == [.today, .following, .saved])
    #expect(!sections.flatMap(\.items).contains(.settings))
  }

  @Test func iPadAndIPhoneKeepSettings() {
    for platform in [ShellPlatform.pad, .phone] {
      #expect(ShellSidebar.sections(folders: folders, platform: platform).map(\.tab) == ShellTab.allCases)
    }
  }

  @Test func availableTabsPerPlatform() {
    #expect(ShellTab.available(on: .mac) == [.today, .following, .saved])
    #expect(ShellTab.available(on: .pad) == ShellTab.allCases)
    #expect(ShellTab.available(on: .phone) == ShellTab.allCases)
  }
}

@MainActor
struct ShellNavigationMacTests {
  @Test func aMacWindowNeverStartsOnSettings() {
    let nav = ShellNavigation(selection: .settings, platform: .mac)
    #expect(nav.selection == .today)
    #expect(nav.splitDestination == .today)
  }

  @Test func aMacWindowIgnoresEveryWayIntoSettings() {
    let nav = ShellNavigation(selection: .readLater, platform: .mac)
    nav.selection = .settings
    #expect(nav.selection == .readLater)
    nav.sidebarSelection = .settings
    #expect(nav.splitDestination == .readLater)
    nav.selectedTab = .settings
    #expect(nav.selectedTab == .saved)
    nav.setPath([.settings], for: .settings)
    #expect(nav.selection == .readLater)
    #expect(nav.path(for: .settings) == [])
  }

  @Test func iPadStillReachesSettings() {
    let nav = ShellNavigation(platform: .pad)
    nav.sidebarSelection = .settings
    #expect(nav.selection == .settings)
  }
}

struct ShellRootRowsTests {
  private let folders = [
    ShellFolder(id: "b", name: "Tech", sortOrder: 0),
    ShellFolder(id: "a", name: "News", sortOrder: 0),
  ]

  @Test func followingRootListsAllFollowingThenFoldersFromTheSidebarSource() {
    #expect(ShellSidebar.rootRows(for: .following, folders: folders) == ShellSidebar.items(for: .following, folders: folders))
    #expect(ShellSidebar.rootRows(for: .following, folders: folders) == [.following, .folder(id: "a"), .folder(id: "b")])
  }

  @Test func savedRootListsStarredThenReadLater() {
    #expect(ShellSidebar.rootRows(for: .saved, folders: folders) == ShellSidebar.items(for: .saved, folders: folders))
  }

  @Test func rootListIdentifiersDifferFromTheirScreens() {
    #expect(ShellTab.following.rootListAccessibilityID == "shell.root.following")
    #expect(ShellTab.following.rootListAccessibilityID != ShellDestination.following.accessibilityID)
  }

  @Test func todayAndSettingsRootsAreScreensNotLists() {
    #expect(ShellSidebar.rootRows(for: .today, folders: folders) == nil)
    #expect(ShellSidebar.rootRows(for: .settings, folders: folders) == nil)
  }
}

@MainActor
struct ShellFollowingStackTests {
  @Test func eachFollowingRowPushesOntoTheFollowingStack() {
    for row in [ShellDestination.following, .folder(id: "a")] {
      let nav = ShellNavigation(platform: .phone)
      nav.selectedTab = .following
      nav.setPath([row], for: .following)
      #expect(nav.path(for: .following) == [row])
      #expect(nav.selection == row)
      nav.setPath([], for: .following)
      #expect(nav.path(for: .following) == [])
    }
  }

  /// iPad going compact with All Following selected keeps its feed list on top of the root list.
  @Test func allFollowingFromTheSidebarIsPushedInTabs() {
    let nav = ShellNavigation(platform: .pad)
    nav.sidebarSelection = .following
    #expect(nav.path(for: .following) == [.following])
    #expect(nav.splitDestination == .following)
  }

  /// A root that isn't a row (Saved) or isn't a list (Today) stays the bare root.
  @Test func otherRootsStayUnpushed() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .saved
    #expect(nav.path(for: .saved) == [])
    nav.selection = .today
    #expect(nav.path(for: .today) == [])
  }

  /// Documented (O18): `selection` means "navigate to", so echoing the bare Following root's
  /// value back pushes All Following one level. Not a round-trip.
  @Test func echoingSelectionAtABareFollowingRootPushesAllFollowing() {
    let nav = ShellNavigation(platform: .phone)
    nav.selectedTab = .following
    #expect(nav.path(for: .following) == [])
    #expect(nav.selection == .following)
    nav.selection = nav.selection
    #expect(nav.path(for: .following) == [.following])
    #expect(nav.selection == .following)
    nav.selection = nav.selection
    #expect(nav.path(for: .following) == [.following])
  }

  @Test func aDeletedFolderPopsBackToTheFollowingRoot() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "gone")], for: .following)
    nav.foldersDidChange(ids: [])
    #expect(nav.path(for: .following) == [])
    #expect(nav.selection == .following)
  }
}
