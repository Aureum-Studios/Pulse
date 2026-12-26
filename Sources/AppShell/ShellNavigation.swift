import Observation
import PulseDeepLink
import ReaderPresentation

/// Per-window shell state (AUR-47): one stack per tab, read by both layouts, so switching between
/// the tab bar and the sidebar (iPad Split View / Stage Manager) keeps where the user was.
///
/// Tabs: each tab is a `NavigationStack` rooted at `tab.root` whose path is `path(for:)`; the
/// stack is kept whole (the reader sits on top, AUR-50) and survives switching tabs. Sidebar:
/// the row is the stack's first entry (or the root's row); picking a different row replaces the
/// stack.
///
/// Only the platform's areas are reachable (`ShellTab.available(on:)`): a Mac window can never
/// select, push or start on Settings (PQ1), so it can't be stranded on a screen with no row.
@MainActor
@Observable
public final class ShellNavigation {
  private let tabs: [ShellTab]
  private var currentTab: ShellTab
  private var stacks: [ShellTab: [ShellDestination]] = [:]

  /// The article a deep link (a Today widget tap, AUR-56) asked to open, shown over the shell until
  /// dismissed. See `ShellNavigation+DeepLink.swift`.
  public internal(set) var openedArticle: ArticleDeepLink?

  /// A `selection` outside the platform's areas starts on Today.
  public init(selection: ShellDestination = .today, platform: ShellPlatform) {
    tabs = ShellTab.available(on: platform)
    currentTab = .today
    self.selection = selection
  }

  /// Changing tabs keeps every tab's stack. A tab the platform doesn't show is ignored.
  public var selectedTab: ShellTab {
    get { currentTab }
    set { if tabs.contains(newValue) { currentTab = newValue } }
  }

  /// The screen on top of the selected tab. Setting it means "navigate to": it switches to the
  /// destination's tab with just that screen above the root; a root the tab lists as a row (All
  /// Following) is pushed too, so its screen, not the root list, shows on iPhone. Destinations the
  /// platform doesn't show are ignored.
  ///
  /// Not a round-trip at a bare Following root: the getter returns `.following` for the empty
  /// stack, and writing that back pushes All Following one level (`[.following]`). Write it only to
  /// navigate, never to echo what was read.
  public var selection: ShellDestination {
    get { path(for: selectedTab).last ?? selectedTab.root }
    set {
      let tab = newValue.tab
      guard tabs.contains(tab) else { return }
      currentTab = tab
      // Assumes whether a tab's root is one of its rows never depends on folders (folders only
      // add `.folder` rows, never a root), so the lookup can pass none.
      let rootIsRow = ShellSidebar.rootRows(for: tab, folders: [])?.contains(tab.root) ?? false
      stacks[tab] = newValue == tab.root && !rootIsRow ? [] : [newValue]
    }
  }

  /// What the split view's middle column shows: the sidebar row of the selected tab's stack.
  public var splitDestination: ShellDestination {
    ShellSidebar.row(for: path(for: selectedTab).first ?? selectedTab.root)
  }

  /// `List(selection:)` binding. Re-setting the row the stack starts from keeps what's pushed
  /// above it; `nil` keeps the selection (the sidebar always has a row selected). A bare Saved root
  /// shows as Starred, so picking Starred there pushes it: going compact then shows Starred, not
  /// the Saved list.
  public var sidebarSelection: ShellDestination? {
    get { splitDestination }
    set {
      // A reader at the bottom of the stack (Today) counts as the row it was opened from.
      guard let newValue, newValue != path(for: selectedTab).first?.listDestination else { return }
      selection = newValue
    }
  }

  // MARK: - Saved + reader (AUR-50)

  /// The Saved area's Starred / Read Later switch, in order: the Saved rows.
  public static var savedSwitchOptions: [ShellDestination] { ShellSidebar.items(for: .saved, folders: []) }

  /// Which list the Saved area shows (a bare Saved root shows Starred). Setting it switches lists
  /// in place: the Saved stack becomes just that list (a reader open over the other list closes),
  /// never a push, so flipping back and forth doesn't grow the stack. Non-Saved values are ignored,
  /// and so is writing back the list already shown (a `Picker` echoing its selection), which keeps
  /// an open reader and never takes the selected tab.
  public var savedSwitch: ShellDestination {
    get { ShellSidebar.row(for: path(for: .saved).first ?? ShellTab.saved.root) }
    set {
      guard Self.savedSwitchOptions.contains(newValue), newValue != savedSwitch else { return }
      selection = newValue
    }
  }

  /// The article open in the selected tab: the top of its stack, if that's the reader. The split
  /// view's detail column shows it; on iPhone it's the pushed screen.
  public var reader: ReaderPagingContext<String>? {
    guard case .reader(let context) = path(for: selectedTab).last else { return nil }
    return context
  }

  /// Opens an article over the list it came from, in that list's tab (any tab), and selects the
  /// tab. A reader already on top is replaced (swipe next/prev), never stacked. If the list isn't
  /// on top of the stack (a bare Saved root showing Starred, a deep link) the tab navigates to it
  /// first, so going compact or tapping Back lands on the list the reader pages through.
  public func openReader(_ context: ReaderPagingContext<String>) {
    let reader = ShellDestination.reader(context)
    let tab = reader.tab
    guard tabs.contains(tab) else { return }
    var base = path(for: tab)
    while base.last?.isReader == true { base.removeLast() }
    let list = reader.listDestination
    if base.last != list && !(base.isEmpty && list == tab.root) {
      selection = list
      base = path(for: tab)
    }
    stacks[tab] = base + [reader]
    currentTab = tab
  }

  /// The tab's stack above its root.
  public func path(for tab: ShellTab) -> [ShellDestination] {
    stacks[tab] ?? []
  }

  /// A push or pop in `tab`'s stack, which also selects `tab`.
  ///
  /// The whole path is rejected, for every tab, selected or not, if any entry belongs to another
  /// tab, or if the platform doesn't show `tab`: the stack stays as it was and the selected tab
  /// doesn't change. It's rejected silently (no Debug assertion), because tests pass bad paths on
  /// purpose. The reader belongs to the tab of the list it was opened from (AUR-50), so a reader
  /// from another tab's list is rejected too.
  ///
  /// Writing back a tab's unchanged path is a no-op: `TabView` keeps every tab's
  /// `NavigationStack` alive, and a hidden tab echoing its path must not take over the window.
  ///
  /// The reader is only ever the top of a stack (``openReader(_:)`` replaces it, never stacks
  /// it): a path with a reader below the top, or with more than one, is rejected whole.
  public func setPath(_ path: [ShellDestination], for tab: ShellTab) {
    guard tabs.contains(tab), path.allSatisfy({ $0.tab == tab }) else { return }
    guard path.dropLast().allSatisfy({ !$0.isReader }) else { return }
    guard path != self.path(for: tab) else { return }
    stacks[tab] = path
    selectedTab = tab
  }

  /// Folders changed (sync, delete): a stack is cut below the first folder that's gone, so a
  /// deleted folder falls back to whatever was under it. On iPhone that's the Following root list
  /// (or All Following, if it was pushed under the folder); in the split view the sidebar row
  /// falls back to All Following, the bare Following root's row. A reader opened from a folder
  /// counts as that folder, so a reader left over a deleted folder goes too.
  public func foldersDidChange(ids: Set<String>) {
    for (tab, stack) in stacks {
      let gone = stack.firstIndex {
        if case .folder(let id) = $0.listDestination { return !ids.contains(id) }
        return false
      }
      if let gone { stacks[tab] = Array(stack[..<gone]) }
    }
  }
}
