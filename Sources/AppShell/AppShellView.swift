#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The app shell (AUR-47): iPhone tab bar, iPad/Mac `NavigationSplitView` (sidebar | screen |
/// reader). `ShellLayout` picks one from the platform and the live horizontal size class, so Split
/// View, Stage Manager and Mac window resizes switch layouts in place; `navigation` is shared, so
/// the user stays where they were.
///
/// `content` renders a destination (the app owns the screens); `detail` is the reader column.
public struct AppShellView<Content: View, Detail: View>: View {
  @Bindable private var navigation: ShellNavigation
  private let folders: [ShellFolder]
  private let content: (ShellDestination) -> Content
  private let detail: () -> Detail
  /// All three columns to start with, so the sidebar shows on iPad portrait too; the user can hide it.
  @State private var columnVisibility: NavigationSplitViewVisibility = .all
  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  #endif

  public init(
    navigation: ShellNavigation,
    folders: [ShellFolder],
    @ViewBuilder content: @escaping (ShellDestination) -> Content,
    @ViewBuilder detail: @escaping () -> Detail
  ) {
    self.navigation = navigation
    self.folders = folders
    self.content = content
    self.detail = detail
  }

  public var body: some View {
    switch layout {
    case .tabs: tabs
    case .split: split
    }
  }

  private var layout: ShellLayout {
    #if os(iOS)
    let width: ShellWidthClass? =
      switch horizontalSizeClass {
      case .compact: .compact
      case .regular: .regular
      default: nil
      }
    return ShellLayout.resolve(platform: .current, width: width)
    #else
    return ShellLayout.resolve(platform: .current, width: .regular)
    #endif
  }

  // MARK: - iPhone (and compact iPad)

  private var tabs: some View {
    TabView(selection: $navigation.selectedTab) {
      ForEach(ShellTab.available(on: .current)) { tab in
        NavigationStack(path: path(for: tab)) {
          root(of: tab)
            .navigationDestination(for: ShellDestination.self) { content($0) }
        }
        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
        .tag(tab)
      }
    }
  }

  /// Following and Saved list their rows (PQ2); Today and Settings are screens of their own.
  @ViewBuilder private func root(of tab: ShellTab) -> some View {
    if let rows = ShellSidebar.rootRows(for: tab, folders: folders) {
      ShellRootList(tab: tab, rows: rows, folders: folders)
    } else {
      content(tab.root)
    }
  }

  private func path(for tab: ShellTab) -> Binding<[ShellDestination]> {
    Binding(
      get: { navigation.path(for: tab) },
      set: { navigation.setPath($0, for: tab) })
  }

  // MARK: - iPad / Mac

  private var split: some View {
    NavigationSplitView(columnVisibility: $columnVisibility) {
      List(selection: $navigation.sidebarSelection) {
        ForEach(ShellSidebar.sections(folders: folders, platform: .current)) { section in
          Section(section.tab.title) {
            ForEach(section.items, id: \.self) { item in
              NavigationLink(value: item) {
                Label(item.title(folders: folders), systemImage: item.systemImage)
              }
              .accessibilityIdentifier(item.sidebarAccessibilityID)
            }
          }
        }
      }
      .navigationTitle(ShellCopy.appTitle)
      .navigationSplitViewColumnWidth(min: 180, ideal: 220)
    } content: {
      // The row's screen, with what it pushes (a feed over its grid, AUR-49) on top.
      NavigationStack(path: $navigation.splitPath) {
        content(navigation.splitDestination)
          .navigationDestination(for: ShellDestination.self) { content($0) }
      }
      .navigationSplitViewColumnWidth(min: 260, ideal: 340)
    } detail: {
      detail()
    }
  }
}

/// An iPhone tab root that lists its area's rows (Following, Saved; PQ2); each row pushes onto
/// the tab's stack.
public struct ShellRootList: View {
  private let tab: ShellTab
  private let rows: [ShellDestination]
  private let folders: [ShellFolder]

  public init(tab: ShellTab, rows: [ShellDestination], folders: [ShellFolder]) {
    self.tab = tab
    self.rows = rows
    self.folders = folders
  }

  public var body: some View {
    List {
      ForEach(rows, id: \.self) { row in
        NavigationLink(value: row) {
          Label(row.title(folders: folders), systemImage: row.systemImage)
        }
        .accessibilityIdentifier(row.linkAccessibilityID)
      }
    }
    .navigationTitle(tab.title)
    .accessibilityIdentifier(tab.rootListAccessibilityID)
  }
}

extension ShellPlatform {
  /// The device this process runs on.
  @MainActor public static var current: ShellPlatform {
    #if os(macOS)
    return .mac
    #elseif canImport(UIKit)
    return UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    #else
    return .pad
    #endif
  }
}
#endif
