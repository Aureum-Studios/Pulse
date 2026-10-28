/// Device family the shell runs on.
public enum ShellPlatform: Sendable {
  case phone
  case pad
  case mac
}

/// Horizontal size class, mirrored from SwiftUI so the rule tests on Linux.
public enum ShellWidthClass: Sendable {
  case compact
  case regular
}

/// Tab bar or sidebar (AUR-47). Re-evaluated on every size-class change (Split View, Stage
/// Manager, rotation, Mac window resize), so the layout follows the window with no relaunch.
public enum ShellLayout: Sendable {
  case tabs
  case split

  /// iPhone: always tabs (even regular-width landscape). iPad: sidebar, tabs when compact.
  /// Mac: always the sidebar. An unknown width counts as regular.
  public static func resolve(platform: ShellPlatform, width: ShellWidthClass?) -> ShellLayout {
    switch platform {
    case .phone: .tabs
    case .pad: width == .compact ? .tabs : .split
    case .mac: .split
    }
  }
}
