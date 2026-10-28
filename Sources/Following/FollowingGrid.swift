import AppShell
import Foundation

/// How the grid orders tiles (story 56).
public enum FollowingSort: String, CaseIterable, Hashable, Sendable {
  /// One section, by name.
  case name
  /// A section per folder (sidebar order), then feeds in no folder.
  case folder
}

/// Which feeds the grid shows: All Following or one folder (the shell's rows filter by folder).
public enum FollowingScope: Hashable, Sendable {
  case all
  case folder(id: String)

  /// `nil` for destinations that aren't a Following grid.
  public init?(_ destination: ShellDestination) {
    switch destination {
    case .following: self = .all
    case .folder(let id): self = .folder(id: id)
    default: return nil
    }
  }
}

extension ShellDestination {
  /// The grid a scope shows: the inverse of `FollowingScope.init?(_:)`.
  public init(_ scope: FollowingScope) {
    switch scope {
    case .all: self = .following
    case .folder(let id): self = .folder(id: id)
    }
  }
}

public struct FollowingSection: Hashable, Identifiable, Sendable {
  public let id: String
  /// `nil` for the single section sorted by name.
  public let title: String?
  public let feeds: [FollowingFeed]
}

/// The grid's layout rule (AUR-49). Pure: feeds + folders + scope + sort → sections.
public enum FollowingGrid {
  public static func sections(
    feeds: [FollowingFeed], folders: [ShellFolder], scope: FollowingScope, sort: FollowingSort
  ) -> [FollowingSection] {
    switch scope {
    case .folder(let id):
      // One folder is one group already, so sorting by folder changes nothing there.
      return nonEmpty(FollowingSection(id: "folder.\(id)", title: nil, feeds: byName(feeds.filter { $0.folderIDs.contains(id) })))
    case .all:
      switch sort {
      case .name:
        return nonEmpty(FollowingSection(id: "all", title: nil, feeds: byName(feeds)))
      case .folder:
        // A feed in several folders shows in each (folders are many-to-many).
        let known = Set(folders.map(\.id))
        let grouped = ShellSidebar.sorted(folders).flatMap { folder in
          nonEmpty(FollowingSection(
            id: "folder.\(folder.id)", title: folder.name, feeds: byName(feeds.filter { $0.folderIDs.contains(folder.id) })))
        }
        let unfiled = feeds.filter { $0.folderIDs.allSatisfy { !known.contains($0) } }
        return grouped + nonEmpty(FollowingSection(id: "unfiled", title: FollowingCopy.notInAFolder, feeds: byName(unfiled)))
      }
    }
  }

  /// By name as Finder sorts it (case- and diacritic-insensitive, numbers by value), then id.
  static func byName(_ feeds: [FollowingFeed]) -> [FollowingFeed] {
    feeds.sorted { a, b in
      switch a.title.localizedStandardCompare(b.title) {
      case .orderedAscending: return true
      case .orderedDescending: return false
      case .orderedSame: return a.id < b.id
      }
    }
  }

  private static func nonEmpty(_ section: FollowingSection) -> [FollowingSection] {
    section.feeds.isEmpty ? [] : [section]
  }
}
