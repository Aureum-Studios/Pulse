import Observation

/// Per-window shell state (AUR-47): one `selection` read by both layouts, so switching between the
/// tab bar and the sidebar (iPad Split View / Stage Manager) keeps where the user was.
///
/// Tabs: each tab is a stack rooted at `tab.root`; a selection deeper in the tab is that stack's
/// path. Switching tabs returns to the last selection in that tab.
@MainActor
@Observable
public final class ShellNavigation {
  private var current: ShellDestination
  private var lastInTab: [ShellTab: ShellDestination] = [:]

  public init(selection: ShellDestination = .today) {
    current = selection
  }

  public var selection: ShellDestination {
    get { current }
    set {
      current = newValue
      lastInTab[newValue.tab] = newValue
    }
  }

  public var selectedTab: ShellTab {
    get { current.tab }
    set {
      guard newValue != current.tab else { return }
      selection = lastInTab[newValue] ?? newValue.root
    }
  }

  /// Sidebar row for the selection (`.saved` shows as Starred). Setting `nil` keeps the selection:
  /// the sidebar always has a row selected.
  public var sidebarSelection: ShellDestination? {
    get { current == .saved ? .starred : current }
    set { if let newValue { selection = newValue } }
  }

  /// The tab's stack above its root.
  public func path(for tab: ShellTab) -> [ShellDestination] {
    let destination = tab == selectedTab ? current : lastInTab[tab] ?? tab.root
    return destination == tab.root ? [] : [destination]
  }

  /// A push or pop in `tab`'s stack. Destinations outside the tab are ignored.
  public func setPath(_ path: [ShellDestination], for tab: ShellTab) {
    let destination = path.last ?? tab.root
    guard destination.tab == tab else { return }
    selection = destination
  }

  /// Folders changed (sync, delete): a selected folder that's gone falls back to All Following.
  public func foldersDidChange(ids: Set<String>) {
    func fallback(_ destination: ShellDestination) -> ShellDestination {
      if case .folder(let id) = destination, !ids.contains(id) { return .following }
      return destination
    }
    if let following = lastInTab[.following] { lastInTab[.following] = fallback(following) }
    current = fallback(current)
  }
}
