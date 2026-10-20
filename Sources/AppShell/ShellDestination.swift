/// The four top-level areas (AUR-47): the iPhone tab bar and the iPad/Mac sidebar sections.
public enum ShellTab: String, CaseIterable, Hashable, Identifiable, Sendable {
  case today
  case following
  case saved
  case settings

  public var id: String { rawValue }

  /// Where the tab starts (its stack root on iPhone).
  public var root: ShellDestination {
    switch self {
    case .today: .today
    case .following: .following
    case .saved: .saved
    case .settings: .settings
    }
  }

  public var title: String {
    switch self {
    case .today: ShellCopy.today
    case .following: ShellCopy.following
    case .saved: ShellCopy.saved
    case .settings: ShellCopy.settings
    }
  }

  public var systemImage: String {
    switch self {
    case .today: "newspaper"
    case .following: "square.stack"
    case .saved: "bookmark"
    case .settings: "gear"
    }
  }

  public var accessibilityID: String { "shell.tab.\(rawValue)" }
}

/// Every screen the shell can show. The one model behind both layouts: a tab is
/// `destination.tab`, a sidebar row is a destination. Later issues fill in the screens
/// (AUR-48 Today, AUR-49 Following/folders, AUR-50 Saved + reader, AUR-52 Settings); a new
/// sidebar row or pushed screen is a new case here plus its `tab`.
public enum ShellDestination: Hashable, Sendable {
  case today
  /// Every subscription.
  case following
  /// A folder (`SyncStore.Folder.id`).
  case folder(id: String)
  /// Saved tab root on iPhone (Starred / Read Later). Shows as Starred in the sidebar.
  case saved
  case starred
  case readLater
  case settings

  public var tab: ShellTab {
    switch self {
    case .today: .today
    case .following, .folder: .following
    case .saved, .starred, .readLater: .saved
    case .settings: .settings
    }
  }

  public func title(folders: [ShellFolder]) -> String {
    switch self {
    case .today: ShellCopy.today
    case .following: ShellCopy.allFollowing
    case .folder(let id): folders.first { $0.id == id }?.name ?? ShellCopy.folder
    case .saved: ShellCopy.saved
    case .starred: ShellCopy.starred
    case .readLater: ShellCopy.readLater
    case .settings: ShellCopy.settings
    }
  }

  public var systemImage: String {
    switch self {
    case .today: "newspaper"
    case .following: "square.stack"
    case .folder: "folder"
    case .saved: "bookmark"
    case .starred: "star"
    case .readLater: "bookmark"
    case .settings: "gear"
    }
  }

  /// UI-test identifier. Never spoken, so not localized.
  public var accessibilityID: String {
    switch self {
    case .today: "shell.destination.today"
    case .following: "shell.destination.following"
    case .folder(let id): "shell.destination.folder.\(id)"
    case .saved: "shell.destination.saved"
    case .starred: "shell.destination.starred"
    case .readLater: "shell.destination.readLater"
    case .settings: "shell.destination.settings"
    }
  }
}

/// A folder row, mapped by the app from `SyncStore.Folder` so this module stays free of SwiftData.
public struct ShellFolder: Hashable, Identifiable, Sendable {
  public let id: String
  public let name: String
  public let sortOrder: Int

  public init(id: String, name: String, sortOrder: Int) {
    self.id = id
    self.name = name
    self.sortOrder = sortOrder
  }
}
