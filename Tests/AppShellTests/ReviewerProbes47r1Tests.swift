import Testing
@testable import AppShell

/// Reviewer probes from AUR-47 r1 (P1 folder order, P2 stack depth, P3 Saved carry-over,
/// P4 deleted folder in a background tab, P5 identifier uniqueness), kept as regressions.
@MainActor
struct ReviewerProbes47r1Tests {
  @Test func p1_mixedCaseNamesSortLikeFinder() {
    let f = [
      ShellFolder(id: "z", name: "Zeta", sortOrder: 0),
      ShellFolder(id: "a", name: "alpha", sortOrder: 0),
      ShellFolder(id: "e", name: "Éclair", sortOrder: 0),
      ShellFolder(id: "f", name: "Fig", sortOrder: 0),
    ]
    let items = ShellSidebar.sections(folders: f, platform: .pad)[1].items
    #expect(items == [.following, .folder(id: "a"), .folder(id: "e"), .folder(id: "f"), .folder(id: "z")])
  }

  @Test func p2_twoDeepStackSurvivesTheBinding() {
    let nav = ShellNavigation(platform: .phone)
    nav.setPath([.starred, .readLater], for: .saved)
    #expect(nav.path(for: .saved) == [.starred, .readLater])
  }

  @Test func p3_savedRootCarryOver() {
    let nav = ShellNavigation(platform: .phone)
    nav.selectedTab = .saved
    #expect(nav.selection == .saved)
    #expect(nav.sidebarSelection == .starred)
    nav.sidebarSelection = .readLater
    #expect(nav.path(for: .saved) == [.readLater])
    nav.selectedTab = .today
    nav.selectedTab = .saved
    #expect(nav.selection == .readLater)
  }

  @Test func p4_deletedFolderInBackgroundTab() {
    let nav = ShellNavigation(platform: .phone)
    nav.sidebarSelection = .folder(id: "x")
    nav.sidebarSelection = .starred
    nav.foldersDidChange(ids: [])
    #expect(nav.selection == .starred)
    #expect(nav.path(for: .following) == [])
    nav.selectedTab = .following
    #expect(nav.selection == .following)
  }

  @Test func p5_ids() {
    let ids = [ShellDestination.folder(id: "today"), .today, .folder(id: "following"), .following].map(\.accessibilityID)
    #expect(Set(ids).count == ids.count)
  }
}
