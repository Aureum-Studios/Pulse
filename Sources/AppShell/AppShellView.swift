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
    #if os(macOS)
    return ShellLayout.resolve(platform: .mac, width: .regular)
    #elseif os(iOS)
    let platform: ShellPlatform = UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    let width: ShellWidthClass? =
      switch horizontalSizeClass {
      case .compact: .compact
      case .regular: .regular
      default: nil
      }
    return ShellLayout.resolve(platform: platform, width: width)
    #else
    return ShellLayout.resolve(platform: .pad, width: .regular)
    #endif
  }

  // MARK: - iPhone (and compact iPad)

  private var tabs: some View {
    TabView(selection: $navigation.selectedTab) {
      ForEach(ShellTab.allCases) { tab in
        NavigationStack(path: path(for: tab)) {
          content(tab.root)
            .navigationDestination(for: ShellDestination.self) { content($0) }
        }
        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
        .tag(tab)
      }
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
        ForEach(ShellSidebar.sections(folders: folders)) { section in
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
      // Note: no NavigationStack here yet; AUR-49/50 add one before anything pushes in this column.
      content(navigation.splitDestination)
        .navigationSplitViewColumnWidth(min: 260, ideal: 340)
    } detail: {
      detail()
    }
  }
}
#endif
