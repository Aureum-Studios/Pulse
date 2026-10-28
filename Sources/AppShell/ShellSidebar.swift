import Foundation

/// One sidebar section: a tab's title over its rows.
public struct ShellSidebarSection: Hashable, Identifiable, Sendable {
  public let tab: ShellTab
  public let items: [ShellDestination]
  public var id: ShellTab { tab }
}

/// iPad/Mac sidebar (AUR-47): Today; Following (all, then folders); Saved (Starred, Read Later);
/// Settings on iPad only (Mac uses ⌘,). `items(for:folders:)` is the one source for each area's
/// rows: the sidebar, the iPhone Following / Saved root lists and `row(for:)` all read it.
public enum ShellSidebar {
  public static func sections(folders: [ShellFolder], platform: ShellPlatform) -> [ShellSidebarSection] {
    ShellTab.available(on: platform).map { ShellSidebarSection(tab: $0, items: items(for: $0, folders: folders)) }
  }

  /// The rows an iPhone tab root lists (each pushes onto that tab's stack), or `nil` when the root
  /// is a screen of its own (Today, Settings).
  public static func rootRows(for tab: ShellTab, folders: [ShellFolder]) -> [ShellDestination]? {
    switch tab {
    case .following, .saved: items(for: tab, folders: folders)
    case .today, .settings: nil
    }
  }

  /// The rows of one area, in order.
  public static func items(for tab: ShellTab, folders: [ShellFolder]) -> [ShellDestination] {
    switch tab {
    case .today: [.today]
    case .following: [.following] + sorted(folders).map { .folder(id: $0.id) }
    case .saved: [.starred, .readLater]
    case .settings: [.settings]
    }
  }

  /// The sidebar row for a destination: itself; for a pushed-only screen (`.feed`) the row it sits
  /// on (`owningRow`); for a tab root that isn't a row (`.saved`) the area's first row.
  public static func row(for destination: ShellDestination) -> ShellDestination {
    let destination = destination.owningRow
    guard destination == destination.tab.root else { return destination }
    // Assumes a root's row never depends on folders: folders only add `.folder` rows after All
    // Following, so neither the root nor the first row changes when the lookup passes none.
    let rows = items(for: destination.tab, folders: [])
    return rows.contains(destination) ? destination : rows.first ?? destination
  }

  /// The one folder order, shared with the Following grid (AUR-49): sort order, then name as
  /// Finder sorts it (case- and diacritic-insensitive, numbers by value), then id so equal names
  /// stay put.
  public static func sorted(_ folders: [ShellFolder]) -> [ShellFolder] {
    folders.sorted { a, b in
      if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
      switch a.name.localizedStandardCompare(b.name) {
      case .orderedAscending: return true
      case .orderedDescending: return false
      case .orderedSame: return a.id < b.id
      }
    }
  }
}
