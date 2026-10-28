import AppShell
import Foundation
import Testing
@testable import Following

/// Following grid (AUR-49, stories 51/52/56): one tile per feed with its unread count, sorted by
/// name or grouped by folder, and filtered to one folder by the folder rows.
struct FollowingGridTests {
  private func feed(
    _ id: String, _ title: String, unread: Int = 0, folders: [String] = []
  ) -> FollowingFeed {
    FollowingFeed(id: id, title: title, unreadCount: unread, folderIDs: folders)
  }

  private let folders = [
    ShellFolder(id: "tech", name: "Tech", sortOrder: 1),
    ShellFolder(id: "news", name: "News", sortOrder: 0),
  ]

  @Test func allFollowingSortedByNameIsOneSectionOfEveryFeedInFinderOrder() {
    let feeds = [feed("c", "zeta", unread: 2), feed("a", "Alpha", unread: 5), feed("b", "item 10"), feed("d", "item 9")]
    let sections = FollowingGrid.sections(feeds: feeds, folders: folders, scope: .all, sort: .name)
    #expect(sections.count == 1)
    #expect(sections[0].title == nil)
    #expect(sections[0].feeds.map(\.id) == ["a", "d", "b", "c"])
    #expect(sections[0].feeds.map(\.unreadCount) == [5, 0, 0, 2])
  }

  @Test func equalNamesFallBackToIDSoTheOrderIsStable() {
    let feeds = [feed("z", "Same"), feed("a", "same")]
    let ids = FollowingGrid.sections(feeds: feeds, folders: [], scope: .all, sort: .name)[0].feeds.map(\.id)
    #expect(ids == ["a", "z"])
  }

  /// Identical names (no case or diacritic difference) still order by id.
  @Test func identicalNamesOrderByID() {
    let feeds = [feed("z", "Same"), feed("m", "Same"), feed("a", "Same")]
    let ids = FollowingGrid.sections(feeds: feeds, folders: [], scope: .all, sort: .name)[0].feeds.map(\.id)
    #expect(ids == ["a", "m", "z"])
  }

  @Test func feedsInNoFolderAreSortedByNameToo() {
    let feeds = [feed("c", "Zed"), feed("a", "Mid"), feed("b", "Alpha"), feed("t", "Tech one", folders: ["tech"])]
    let sections = FollowingGrid.sections(feeds: feeds, folders: folders, scope: .all, sort: .folder)
    #expect(sections.map(\.title) == ["Tech", "Not in a Folder"])
    #expect(sections.last?.feeds.map(\.id) == ["b", "a", "c"])
  }

  @Test func aScopeAndItsDestinationRoundTrip() {
    for scope in [FollowingScope.all, .folder(id: "tech")] {
      #expect(FollowingScope(ShellDestination(scope)) == scope)
    }
    #expect(ShellDestination(FollowingScope.folder(id: "tech")) == .folder(id: "tech"))
  }

  @Test func groupedByFolderUsesTheSidebarFolderOrderThenFeedsInNoFolder() {
    let feeds = [
      feed("a", "Alpha", folders: ["tech"]),
      feed("b", "Beta", folders: ["news", "tech"]),
      feed("c", "Gamma"),
    ]
    let sections = FollowingGrid.sections(feeds: feeds, folders: folders, scope: .all, sort: .folder)
    #expect(sections.map(\.title) == ["News", "Tech", "Not in a Folder"])
    #expect(sections.map { $0.feeds.map(\.id) } == [["b"], ["a", "b"], ["c"]])
    #expect(Set(sections.map(\.id)).count == sections.count, "section ids are unique")
  }

  @Test func groupedByFolderSkipsEmptyFoldersAndAFolderIDNoFolderHas() {
    let feeds = [feed("a", "Alpha", folders: ["gone"])]
    let sections = FollowingGrid.sections(feeds: feeds, folders: folders, scope: .all, sort: .folder)
    #expect(sections.map(\.title) == ["Not in a Folder"])
  }

  @Test func aFolderScopeShowsOnlyThatFolderSortedByNameWhateverTheSort() {
    let feeds = [feed("a", "Zed", folders: ["tech"]), feed("b", "Beta", folders: ["news"]), feed("c", "Alpha", folders: ["tech"])]
    for sort in FollowingSort.allCases {
      let sections = FollowingGrid.sections(feeds: feeds, folders: folders, scope: .folder(id: "tech"), sort: sort)
      #expect(sections.count == 1, "\(sort)")
      #expect(sections[0].feeds.map(\.id) == ["c", "a"], "\(sort)")
    }
  }

  @Test func noFeedsIsNoSections() {
    #expect(FollowingGrid.sections(feeds: [], folders: folders, scope: .all, sort: .name).isEmpty)
    #expect(FollowingGrid.sections(feeds: [], folders: folders, scope: .all, sort: .folder).isEmpty)
  }

  @Test func theScopeComesFromTheShellDestination() {
    #expect(FollowingScope(.following) == .all)
    #expect(FollowingScope(.folder(id: "x")) == .folder(id: "x"))
    #expect(FollowingScope(.today) == nil)
  }
}

struct FollowingFeedTitleTests {
  @Test func aCustomTitleWinsThenTheFeedTitleThenTheHost() {
    #expect(FollowingFeed.displayTitle(customTitle: "Mine", title: "Theirs", feedURL: "https://a.com/f") == "Mine")
    #expect(FollowingFeed.displayTitle(customTitle: "  ", title: "Theirs", feedURL: "https://a.com/f") == "Theirs")
    #expect(FollowingFeed.displayTitle(customTitle: nil, title: nil, feedURL: "https://www.a.com/f") == "www.a.com")
    #expect(FollowingFeed.displayTitle(customTitle: nil, title: "", feedURL: "not a url") == "not a url")
  }
}
