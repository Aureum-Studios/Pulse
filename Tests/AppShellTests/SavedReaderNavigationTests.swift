import ReaderPresentation
import Testing
@testable import AppShell

/// AUR-50: the Saved area's Starred / Read Later switch, and the reader sitting on top of the
/// stack of the list it was opened from (any tab), on both layouts.
@MainActor
struct SavedReaderNavigationTests {
  private func context(_ source: ReaderPagingSource, _ ids: [String] = ["a", "b", "c"], open: String = "b")
    -> ReaderPagingContext<String>
  {
    ReaderPagingContext(source: source, orderedItemIDs: ids, openedItemID: open)!
  }

  // MARK: Saved switch

  @Test func theSavedSwitchOffersStarredThenReadLater() {
    #expect(ShellNavigation.savedSwitchOptions == [.starred, .readLater])
  }

  @Test func switchingSavedListsReplacesTheListInsteadOfPushing() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    #expect(navigation.savedSwitch == .starred)
    navigation.savedSwitch = .readLater
    #expect(navigation.path(for: .saved) == [.readLater])
    #expect(navigation.sidebarSelection == .readLater)
    navigation.savedSwitch = .starred
    #expect(navigation.path(for: .saved) == [.starred])
  }

  @Test func theSwitchShowsStarredOnABareSavedRootAndIgnoresNonSavedValues() {
    let navigation = ShellNavigation(selection: .saved, platform: .pad)
    #expect(navigation.savedSwitch == .starred)
    navigation.savedSwitch = .today
    #expect(navigation.selectedTab == .saved)
    #expect(navigation.path(for: .saved) == [])
  }

  @Test func switchingDropsAReaderOpenFromTheOtherList() {
    let navigation = ShellNavigation(selection: .starred, platform: .pad)
    navigation.openReader(context(.starred))
    navigation.savedSwitch = .readLater
    #expect(navigation.path(for: .saved) == [.readLater])
    #expect(navigation.reader == nil)
  }

  // MARK: Reader on top of the source list

  @Test func openingAStarredItemPushesTheReaderOnTheStarredList() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    let opened = context(.starred)
    navigation.openReader(opened)
    #expect(navigation.path(for: .saved) == [.starred, .reader(opened)])
    #expect(navigation.reader == opened)
    #expect(navigation.selection == .reader(opened))
  }

  @Test func theReaderBelongsToTheTabOfItsSourceList() {
    #expect(ShellDestination.reader(context(.today)).tab == .today)
    #expect(ShellDestination.reader(context(.feed("f"))).tab == .following)
    #expect(ShellDestination.reader(context(.folder("x"))).tab == .following)
    #expect(ShellDestination.reader(context(.starred)).tab == .saved)
    #expect(ShellDestination.reader(context(.readLater)).tab == .saved)
  }

  @Test func theReaderSitsOnTopOfAnyTabsStack() {
    let navigation = ShellNavigation(platform: .phone)
    let today = context(.today)
    navigation.openReader(today)
    #expect(navigation.selectedTab == .today)
    #expect(navigation.path(for: .today) == [.reader(today)])

    let folder = context(.folder("x"))
    navigation.openReader(folder)
    #expect(navigation.selectedTab == .following)
    #expect(navigation.path(for: .following) == [.folder(id: "x"), .reader(folder)])
    // Today keeps its reader.
    #expect(navigation.path(for: .today) == [.reader(today)])
  }

  @Test func aTabStackMayEndInTheReaderButNotInAnotherTabsReader() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    let starred = context(.starred)
    navigation.setPath([.starred, .reader(starred)], for: .saved)
    #expect(navigation.reader == starred)
    navigation.setPath([.starred, .reader(context(.today))], for: .saved)
    #expect(navigation.path(for: .saved) == [.starred, .reader(starred)])
  }

  @Test func swipingReplacesTheReaderInsteadOfStackingReaders() {
    let navigation = ShellNavigation(selection: .readLater, platform: .phone)
    let opened = context(.readLater)
    navigation.openReader(opened)
    let next = opened.advanced()!
    navigation.openReader(next)
    #expect(navigation.path(for: .saved) == [.readLater, .reader(next)])
  }

  @Test func openingFromABareSavedRootKeepsTheListUnderTheReader() {
    // iPad: the bare Saved root shows Starred; going compact must show Starred under the reader.
    let navigation = ShellNavigation(selection: .saved, platform: .pad)
    let opened = context(.starred)
    navigation.openReader(opened)
    #expect(navigation.path(for: .saved) == [.starred, .reader(opened)])
    #expect(navigation.splitDestination == .starred)
  }

  @Test func theSplitMiddleColumnKeepsTheSourceListWhileTheReaderIsOpen() {
    let navigation = ShellNavigation(platform: .pad)
    let today = context(.today)
    navigation.openReader(today)
    #expect(navigation.splitDestination == .today)
    #expect(navigation.sidebarSelection == .today)
    // Re-picking the row the reader came from keeps the reader.
    navigation.sidebarSelection = .today
    #expect(navigation.reader == today)
    // Another row replaces the stack.
    navigation.sidebarSelection = .starred
    #expect(navigation.reader == nil)
  }

  @Test func theReaderIsNotASidebarRow() {
    #expect(ShellDestination.reader(context(.starred)).listDestination == .starred)
    #expect(ShellSidebar.row(for: .reader(context(.feed("f")))) == .following)
    #expect(ShellSidebar.row(for: .reader(context(.readLater))) == .readLater)
    #expect(ShellDestination.reader(context(.today)).accessibilityID == "shell.destination.reader")
  }

  @Test func deletingTheFolderUnderAReaderClosesIt() {
    let navigation = ShellNavigation(platform: .phone)
    navigation.openReader(context(.folder("x")))
    navigation.foldersDidChange(ids: [])
    #expect(navigation.path(for: .following) == [])
    #expect(navigation.reader == nil)
  }

  @Test func aMacWindowCanOpenTheReaderFromEveryArea() {
    let navigation = ShellNavigation(platform: .mac)
    for source in [ReaderPagingSource.today, .feed("f"), .folder("x"), .starred, .readLater] {
      let opened = context(source)
      navigation.openReader(opened)
      #expect(navigation.reader == opened, "\(source)")
    }
  }

  // MARK: Review round 1

  @Test func echoingTheShownSavedListKeepsAnOpenReader() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    let opened = context(.starred)
    navigation.openReader(opened)
    navigation.savedSwitch = .starred
    #expect(navigation.path(for: .saved) == [.starred, .reader(opened)])
    #expect(navigation.reader == opened)
  }

  @Test func echoingTheSavedSwitchFromAnotherTabKeepsThatTab() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    navigation.selectedTab = .today
    navigation.savedSwitch = navigation.savedSwitch
    #expect(navigation.selectedTab == .today)
    #expect(navigation.path(for: .saved) == [.starred])
  }

  @Test func deletingTheFolderOfAReaderLeftWithoutItsFolderClearsIt() {
    let navigation = ShellNavigation(platform: .phone)
    let folder = context(.folder("gone"))
    navigation.setPath([.reader(folder)], for: .following)
    #expect(navigation.path(for: .following) == [.reader(folder)])
    navigation.foldersDidChange(ids: ["other"])
    #expect(navigation.path(for: .following) == [])
    #expect(navigation.splitDestination != .folder(id: "gone"))
  }

  @Test func replacingAReaderKeepsTheScreensBeneathIt() {
    let navigation = ShellNavigation(platform: .phone)
    let first = context(.folder("x"))
    navigation.setPath([.following, .folder(id: "x"), .reader(first)], for: .following)
    let second = first.advanced()!
    navigation.openReader(second)
    #expect(navigation.path(for: .following) == [.following, .folder(id: "x"), .reader(second)])
  }

  @Test func aPathWithAReaderBelowTheTopOrTwoReadersIsRejected() {
    let navigation = ShellNavigation(selection: .starred, platform: .phone)
    let a = context(.starred)
    let b = a.advanced()!
    navigation.setPath([.starred, .reader(a)], for: .saved)
    navigation.setPath([.starred, .reader(a), .readLater], for: .saved)
    #expect(navigation.path(for: .saved) == [.starred, .reader(a)])
    navigation.setPath([.starred, .reader(a), .reader(b)], for: .saved)
    #expect(navigation.path(for: .saved) == [.starred, .reader(a)])
  }
}
