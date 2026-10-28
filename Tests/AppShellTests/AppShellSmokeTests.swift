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

  @Test func theSavedTabRootIsTheSavedList() {
    #expect(ShellTab.saved.root == .saved)
    #expect(ShellTab.today.root == .today)
    #expect(ShellTab.following.root == .following)
    #expect(ShellTab.settings.root == .settings)
  }

  /// Title and symbol come from the root screen, except Following ("All Following" is the row).
  @Test func tabTitleAndSymbolFollowTheRootDestination() {
    for tab in ShellTab.allCases {
      #expect(tab.systemImage == tab.root.systemImage, "\(tab)")
    }
    #expect(ShellTab.saved.title == ShellDestination.saved.title(folders: []))
    #expect(ShellTab.following.title == "Following")
    #expect(ShellDestination.following.title(folders: []) == "All Following")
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
    let sections = ShellSidebar.sections(folders: folders, platform: .pad)
    #expect(sections.map(\.tab) == [.today, .following, .saved, .settings])
    #expect(sections[0].items == [.today])
    // Folders by sort order, then name.
    #expect(sections[1].items == [.following, .folder(id: "a"), .folder(id: "c"), .folder(id: "b")])
    #expect(sections[2].items == [.starred, .readLater])
    #expect(sections[3].items == [.settings])
  }

  @Test func sidebarWithoutFoldersStillOffersAllFollowing() {
    #expect(ShellSidebar.sections(folders: [], platform: .pad)[1].items == [.following])
  }

  @Test func everySidebarItemBelongsToItsSectionTab() {
    for section in ShellSidebar.sections(folders: folders, platform: .pad) {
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
    let items = ShellSidebar.sections(folders: folders, platform: .pad).flatMap(\.items) + [.saved]
    for ids in [items.map(\.accessibilityID), items.map(\.sidebarAccessibilityID), items.map(\.linkAccessibilityID)] {
      #expect(Set(ids).count == ids.count)
    }
  }

  /// One prefix per role, never `shell.sidebar.shell.destination.…`.
  @Test func identifiersHaveOnePrefix() {
    #expect(ShellDestination.starred.accessibilityID == "shell.destination.starred")
    #expect(ShellDestination.starred.sidebarAccessibilityID == "shell.sidebar.starred")
    #expect(ShellDestination.readLater.linkAccessibilityID == "shell.link.readLater")
    #expect(ShellDestination.folder(id: "x").sidebarAccessibilityID == "shell.sidebar.folder.x")
  }

  /// Finder order within a sort order: case- and diacritic-insensitive, numbers by value.
  @Test func foldersSortLikeFinderWithinASortOrder() {
    let names = ["Zeta", "alpha", "Éclair", "Fig", "folder 10", "folder 2"]
    let f = names.enumerated().map { ShellFolder(id: "\($0.offset)", name: $0.element, sortOrder: 0) }
    let sorted = ShellSidebar.items(for: .following, folders: f).dropFirst().map { $0.title(folders: f) }
    #expect(sorted == ["alpha", "Éclair", "Fig", "folder 2", "folder 10", "Zeta"])
  }

  @Test func sortOrderWinsOverNameAndIdBreaksTies() {
    let f = [
      ShellFolder(id: "2", name: "Same", sortOrder: 0),
      ShellFolder(id: "1", name: "same", sortOrder: 0),
      ShellFolder(id: "0", name: "Aardvark", sortOrder: 1),
    ]
    #expect(ShellSidebar.items(for: .following, folders: f) == [.following, .folder(id: "1"), .folder(id: "2"), .folder(id: "0")])
  }

  /// One source for each area's rows: the sidebar sections and the iPhone Saved list read it.
  @Test func savedAreaChildrenAreStarredThenReadLater() {
    #expect(ShellSidebar.items(for: .saved, folders: folders) == [.starred, .readLater])
    for section in ShellSidebar.sections(folders: folders, platform: .pad) {
      #expect(section.items == ShellSidebar.items(for: section.tab, folders: folders))
    }
  }

  /// A tab root that isn't a sidebar row (`.saved`) shows as that area's first row.
  @Test func sidebarRowForEachRoot() {
    #expect(ShellSidebar.row(for: .saved) == ShellSidebar.items(for: .saved, folders: []).first)
    #expect(ShellSidebar.row(for: .today) == .today)
    #expect(ShellSidebar.row(for: .following) == .following)
    #expect(ShellSidebar.row(for: .folder(id: "a")) == .folder(id: "a"))
    #expect(ShellSidebar.row(for: .readLater) == .readLater)
  }
}

@MainActor
struct ShellNavigationTests {
  @Test func startsOnToday() {
    let nav = ShellNavigation(platform: .phone)
    #expect(nav.selection == .today)
    #expect(nav.selectedTab == .today)
  }

  @Test func switchingTabsGoesToTheTabRootThenBackToWhereYouWere() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .folder(id: "a")
    #expect(nav.selectedTab == .following)

    nav.selectedTab = .saved
    #expect(nav.selection == ShellTab.saved.root)
    nav.selectedTab = .following
    #expect(nav.selection == .folder(id: "a"))
  }

  @Test func reselectingTheCurrentTabKeepsTheSelection() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .readLater
    nav.selectedTab = .saved
    #expect(nav.selection == .readLater)
  }

  /// iPad going compact (Split View / Stage Manager) and back: the one selection carries over.
  @Test func sidebarSelectionShowsUpAsTheTabPlusItsStackAndBack() {
    let nav = ShellNavigation(platform: .phone)
    nav.sidebarSelection = .folder(id: "a")
    #expect(nav.selectedTab == .following)
    #expect(nav.path(for: .following) == [.folder(id: "a")])
    #expect(nav.path(for: .today) == [])

    nav.setPath([], for: .following)
    #expect(nav.selection == .following)
    #expect(nav.sidebarSelection == .following)
  }

  @Test func theSavedTabRootSelectsStarredInTheSidebar() {
    let nav = ShellNavigation(platform: .phone)
    nav.selectedTab = .saved
    #expect(nav.path(for: .saved) == [])
    #expect(nav.sidebarSelection == .starred)
  }

  @Test func pushingInAnotherTabsStackSwitchesToThatTab() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.readLater], for: .saved)
    #expect(nav.selection == .readLater)
    #expect(nav.selectedTab == .saved)
  }

  @Test func aPathOutsideTheTabIsIgnored() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.settings], for: .following)
    #expect(nav.selection == .today)
  }

  @Test func clearingTheSidebarSelectionKeepsTheCurrentOne() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .readLater
    nav.sidebarSelection = nil
    #expect(nav.selection == .readLater)
  }

  @Test func aDeletedFolderFallsBackToAllFollowing() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .folder(id: "gone")
    nav.selectedTab = .today
    nav.foldersDidChange(ids: ["a"])
    nav.selectedTab = .following
    #expect(nav.selection == .following)

    nav.selection = .folder(id: "a")
    nav.foldersDidChange(ids: [])
    #expect(nav.selection == .following)
  }

  @Test func aStartingScreenIsRememberedInItsTab() {
    let nav = ShellNavigation(selection: .folder(id: "a"), platform: .phone)
    nav.selectedTab = .today
    nav.selectedTab = .following
    #expect(nav.selection == .folder(id: "a"))
  }

  // MARK: Real per-tab stacks (AUR-50 pushes the reader on top)

  @Test func aTwoDeepStackRoundTripsAndTheTopIsTheSelection() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "a"), .folder(id: "b")], for: .following)
    #expect(nav.path(for: .following) == [.folder(id: "a"), .folder(id: "b")])
    #expect(nav.selection == .folder(id: "b"))
    // The sidebar keeps the row the stack started from.
    #expect(nav.sidebarSelection == .folder(id: "a"))
    #expect(nav.splitDestination == .folder(id: "a"))
  }

  @Test func backPopsOneLevelAtATime() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.starred, .readLater], for: .saved)
    nav.setPath([.starred], for: .saved)
    #expect(nav.selection == .starred)
    nav.setPath([], for: .saved)
    #expect(nav.selection == .saved)
  }

  @Test func otherTabsKeepTheirWholeStack() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "a"), .folder(id: "b")], for: .following)
    nav.selectedTab = .saved
    #expect(nav.path(for: .following) == [.folder(id: "a"), .folder(id: "b")])
    nav.selectedTab = .following
    #expect(nav.selection == .folder(id: "b"))
  }

  /// The List re-sets its current row: that must not drop what's pushed above it.
  @Test func reselectingTheSameSidebarRowKeepsTheStack() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "a"), .folder(id: "b")], for: .following)
    nav.sidebarSelection = .folder(id: "a")
    #expect(nav.path(for: .following) == [.folder(id: "a"), .folder(id: "b")])
    // All Following is a pushed row on iPhone (PQ2), so picking it keeps its feed list on top.
    nav.sidebarSelection = .following
    #expect(nav.path(for: .following) == [.following])
  }

  @Test func aDeletedFolderCutsTheStackBelowIt() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.folder(id: "a"), .folder(id: "gone"), .folder(id: "b")], for: .following)
    nav.foldersDidChange(ids: ["a", "b"])
    #expect(nav.path(for: .following) == [.folder(id: "a")])
  }

  @Test func aFolderThatStillExistsStaysSelected() {
    let nav = ShellNavigation(platform: .phone)
    nav.selection = .folder(id: "a")
    nav.foldersDidChange(ids: ["a", "b"])
    #expect(nav.selection == .folder(id: "a"))
  }
}
