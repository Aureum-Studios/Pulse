import Testing
@testable import AppShell

/// Shell smoke (AUR-47): one destination model drives the iPhone tab bar and the iPad/Mac sidebar,
/// and the layout follows platform + width class, so resizing never needs a relaunch.
struct ShellTabTests {
  @Test func iPhoneTabBarIsTodayFollowingSavedSettingsInOrder() {
    #expect(ShellTab.allCases == [.today, .following, .saved, .settings])
    #expect(ShellTab.allCases.map(\.title) == ["Today", "Following", "Saved", "Settings"])
  }

  @Test func everyTabHasARootDestinationInsideIt() {
    for tab in ShellTab.allCases {
      #expect(tab.root.tab == tab, "\(tab)")
    }
  }

  @Test func tabIdentifiersAreDistinct() {
    let ids = ShellTab.allCases.map(\.accessibilityID)
    #expect(Set(ids).count == ids.count)
  }
}

struct ShellLayoutTests {
  @Test func iPhoneAlwaysGetsTabsEvenInRegularWidthLandscape() {
    #expect(ShellLayout.resolve(platform: .phone, width: .compact) == .tabs)
    #expect(ShellLayout.resolve(platform: .phone, width: .regular) == .tabs)
    #expect(ShellLayout.resolve(platform: .phone, width: nil) == .tabs)
  }

  @Test func iPadIsASplitViewUntilSplitViewOrStageManagerMakesItCompact() {
    #expect(ShellLayout.resolve(platform: .pad, width: .regular) == .split)
    #expect(ShellLayout.resolve(platform: .pad, width: nil) == .split)
    #expect(ShellLayout.resolve(platform: .pad, width: .compact) == .tabs)
  }

  @Test func macIsAlwaysASplitViewAtAnyWindowSize() {
    #expect(ShellLayout.resolve(platform: .mac, width: .regular) == .split)
    #expect(ShellLayout.resolve(platform: .mac, width: .compact) == .split)
    #expect(ShellLayout.resolve(platform: .mac, width: nil) == .split)
  }
}

struct ShellSidebarTests {
  private let folders = [
    ShellFolder(id: "b", name: "Tech", sortOrder: 1),
    ShellFolder(id: "a", name: "News", sortOrder: 0),
    ShellFolder(id: "c", name: "Art", sortOrder: 1),
  ]

  @Test func sidebarHasTodayFollowingWithFoldersSavedThenSettings() {
    let sections = ShellSidebar.sections(folders: folders)
    #expect(sections.map(\.tab) == [.today, .following, .saved, .settings])
    #expect(sections[0].items == [.today])
    // Folders by sort order, then name.
    #expect(sections[1].items == [.following, .folder(id: "a"), .folder(id: "c"), .folder(id: "b")])
    #expect(sections[2].items == [.starred, .readLater])
    #expect(sections[3].items == [.settings])
  }

  @Test func sidebarWithoutFoldersStillOffersAllFollowing() {
    #expect(ShellSidebar.sections(folders: [])[1].items == [.following])
  }

  @Test func everySidebarItemBelongsToItsSectionTab() {
    for section in ShellSidebar.sections(folders: folders) {
      for item in section.items { #expect(item.tab == section.tab, "\(item)") }
    }
  }

  @Test func titlesComeFromTheDestinationOrTheFolderName() {
    #expect(ShellDestination.starred.title(folders: folders) == "Starred")
    #expect(ShellDestination.readLater.title(folders: folders) == "Read Later")
    #expect(ShellDestination.following.title(folders: folders) == "All Following")
    #expect(ShellDestination.folder(id: "b").title(folders: folders) == "Tech")
  }

  @Test func destinationIdentifiersAreDistinct() {
    let ids = ShellSidebar.sections(folders: folders).flatMap(\.items).map(\.accessibilityID)
    #expect(Set(ids).count == ids.count)
  }
}

@MainActor
struct ShellNavigationTests {
  @Test func startsOnToday() {
    let nav = ShellNavigation()
    #expect(nav.selection == .today)
    #expect(nav.selectedTab == .today)
  }

  @Test func switchingTabsGoesToTheTabRootThenBackToWhereYouWere() {
    let nav = ShellNavigation()
    nav.selection = .folder(id: "a")
    #expect(nav.selectedTab == .following)

    nav.selectedTab = .saved
    #expect(nav.selection == ShellTab.saved.root)
    nav.selectedTab = .following
    #expect(nav.selection == .folder(id: "a"))
  }

  @Test func reselectingTheCurrentTabKeepsTheSelection() {
    let nav = ShellNavigation()
    nav.selection = .readLater
    nav.selectedTab = .saved
    #expect(nav.selection == .readLater)
  }

  /// iPad going compact (Split View / Stage Manager) and back: the one selection carries over.
  @Test func sidebarSelectionShowsUpAsTheTabPlusItsStackAndBack() {
    let nav = ShellNavigation()
    nav.sidebarSelection = .folder(id: "a")
    #expect(nav.selectedTab == .following)
    #expect(nav.path(for: .following) == [.folder(id: "a")])
    #expect(nav.path(for: .today) == [])

    nav.setPath([], for: .following)
    #expect(nav.selection == .following)
    #expect(nav.sidebarSelection == .following)
  }

  @Test func theSavedTabRootSelectsStarredInTheSidebar() {
    let nav = ShellNavigation()
    nav.selectedTab = .saved
    #expect(nav.path(for: .saved) == [])
    #expect(nav.sidebarSelection == .starred)
  }

  @Test func pushingInAnotherTabsStackSwitchesToThatTab() {
    let nav = ShellNavigation()
    nav.setPath([.readLater], for: .saved)
    #expect(nav.selection == .readLater)
    #expect(nav.selectedTab == .saved)
  }

  @Test func aPathOutsideTheTabIsIgnored() {
    let nav = ShellNavigation()
    nav.setPath([.settings], for: .following)
    #expect(nav.selection == .today)
  }

  @Test func clearingTheSidebarSelectionKeepsTheCurrentOne() {
    let nav = ShellNavigation()
    nav.selection = .readLater
    nav.sidebarSelection = nil
    #expect(nav.selection == .readLater)
  }

  @Test func aDeletedFolderFallsBackToAllFollowing() {
    let nav = ShellNavigation()
    nav.selection = .folder(id: "gone")
    nav.selectedTab = .today
    nav.foldersDidChange(ids: ["a"])
    nav.selectedTab = .following
    #expect(nav.selection == .following)

    nav.selection = .folder(id: "a")
    nav.foldersDidChange(ids: [])
    #expect(nav.selection == .following)
  }

  @Test func aFolderThatStillExistsStaysSelected() {
    let nav = ShellNavigation()
    nav.selection = .folder(id: "a")
    nav.foldersDidChange(ids: ["a", "b"])
    #expect(nav.selection == .folder(id: "a"))
  }
}
