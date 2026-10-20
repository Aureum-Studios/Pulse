/// One sidebar section: a tab's title over its rows.
public struct ShellSidebarSection: Hashable, Identifiable, Sendable {
  public let tab: ShellTab
  public let items: [ShellDestination]
  public var id: ShellTab { tab }
}

/// iPad/Mac sidebar (AUR-47): Today; Following (all, then folders); Saved (Starred, Read Later);
/// Settings.
public enum ShellSidebar {
  public static func sections(folders: [ShellFolder]) -> [ShellSidebarSection] {
    let sorted = folders.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    return ShellTab.allCases.map { tab in
      let items: [ShellDestination] =
        switch tab {
        case .today: [.today]
        case .following: [.following] + sorted.map { .folder(id: $0.id) }
        case .saved: [.starred, .readLater]
        case .settings: [.settings]
        }
      return ShellSidebarSection(tab: tab, items: items)
    }
  }
}
