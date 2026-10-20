import Observation

/// Per-window shell state (AUR-47): one stack per tab, read by both layouts, so switching between
/// the tab bar and the sidebar (iPad Split View / Stage Manager) keeps where the user was.
///
/// Tabs: each tab is a `NavigationStack` rooted at `tab.root` whose path is `path(for:)`; the
/// stack is kept whole (AUR-50 pushes the reader on top) and survives switching tabs. Sidebar:
/// the row is the stack's first entry (or the root's row); picking a different row replaces the
/// stack.
@MainActor
@Observable
public final class ShellNavigation {
  public var selectedTab: ShellTab
  private var stacks: [ShellTab: [ShellDestination]] = [:]

  public init(selection: ShellDestination = .today) {
    selectedTab = selection.tab
    self.selection = selection
  }

  /// The screen on top of the selected tab. Setting it switches to its tab with just that screen
  /// above the root.
  public var selection: ShellDestination {
    get { path(for: selectedTab).last ?? selectedTab.root }
    set {
      selectedTab = newValue.tab
      stacks[newValue.tab] = newValue == newValue.tab.root ? [] : [newValue]
    }
  }

  /// What the split view's middle column shows: the sidebar row of the selected tab's stack.
  public var splitDestination: ShellDestination {
    ShellSidebar.row(for: path(for: selectedTab).first ?? selectedTab.root)
  }

  /// `List(selection:)` binding. Re-setting the current row keeps what's pushed above it; `nil`
  /// keeps the selection (the sidebar always has a row selected).
  public var sidebarSelection: ShellDestination? {
    get { splitDestination }
    set {
      guard let newValue, newValue != splitDestination else { return }
      selection = newValue
    }
  }

  /// The tab's stack above its root.
  public func path(for tab: ShellTab) -> [ShellDestination] {
    stacks[tab] ?? []
  }

  /// A push or pop in `tab`'s stack. A path with a destination from another tab is ignored.
  public func setPath(_ path: [ShellDestination], for tab: ShellTab) {
    guard path.allSatisfy({ $0.tab == tab }) else { return }
    stacks[tab] = path
    selectedTab = tab
  }

  /// Folders changed (sync, delete): a stack is cut below the first folder that's gone, so a
  /// deleted folder falls back to whatever was under it (All Following at the bottom).
  public func foldersDidChange(ids: Set<String>) {
    for (tab, stack) in stacks {
      let gone = stack.firstIndex {
        if case .folder(let id) = $0 { return !ids.contains(id) }
        return false
      }
      if let gone { stacks[tab] = Array(stack[..<gone]) }
    }
  }
}
