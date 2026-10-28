import ReaderPresentation

/// The four top-level areas (AUR-47): the iPhone tab bar and the iPad/Mac sidebar sections.
public enum ShellTab: String, CaseIterable, Hashable, Identifiable, Sendable {
  case today
  case following
  case saved
  case settings

  public var id: String { rawValue }

  /// The areas a platform shows. Mac has no Settings area: ⌘, opens the Settings window (PQ1).
  public static func available(on platform: ShellPlatform) -> [ShellTab] {
    platform == .mac ? allCases.filter { $0 != .settings } : allCases
  }

  /// Where the tab starts (its stack root on iPhone).
  public var root: ShellDestination {
    switch self {
    case .today: .today
    case .following: .following
    case .saved: .saved
    case .settings: .settings
    }
  }

  /// The root screen's title, except Following: the tab is "Following", its root row "All Following".
  public var title: String {
    self == .following ? ShellCopy.following : root.title(folders: [])
  }

  public var systemImage: String { root.systemImage }

  /// The iPhone root list of a tab that lists rows (Following, Saved). UI-test identifier.
  public var rootListAccessibilityID: String { "shell.root.\(rawValue)" }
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
  /// The Saved area as a whole (iPhone Saved tab root listing Starred and Read Later): the umbrella,
  /// not SyncStore's `isSavedForLater`. Its sidebar row is the area's first (`ShellSidebar.row(for:)`).
  case saved
  /// Starred items (SyncStore `ItemState.isStarred`).
  case starred
  /// Read Later: SyncStore `ItemState.isSavedForLater`.
  case readLater
  case settings
  /// The reader (AUR-50), on top of the stack of the list it was opened from: it belongs to that
  /// list's tab, so swipe next/prev pages within the list (`ReaderPagingContext`). Never a row.
  case reader(ReaderPagingContext<String>)

  public var tab: ShellTab {
    switch self {
    case .today: .today
    case .following, .folder: .following
    case .saved, .starred, .readLater: .saved
    case .settings: .settings
    case .reader: listDestination.tab
    }
  }

  /// The list screen a reader was opened from (a feed has no screen of its own yet, so its
  /// reader sits under All Following); any other destination is its own list.
  public var listDestination: ShellDestination {
    guard case .reader(let context) = self else { return self }
    switch context.source.list {
    case .today: return .today
    case .feed: return .following
    case .folder(let id): return .folder(id: id)
    case .starred: return .starred
    case .readLater: return .readLater
    }
  }

  public var isReader: Bool {
    if case .reader = self { return true }
    return false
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
    case .reader: ShellCopy.article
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
    case .reader: "doc.richtext"
    }
  }

  /// Stable name inside identifiers (`folder.<id>` for folders).
  public var accessibilityName: String {
    switch self {
    case .today: "today"
    case .following: "following"
    case .folder(let id): "folder.\(id)"
    case .saved: "saved"
    case .starred: "starred"
    case .readLater: "readLater"
    case .settings: "settings"
    case .reader: "reader"
    }
  }

  // UI-test identifiers, one prefix per role. Never spoken, so not localized.
  /// The screen.
  public var accessibilityID: String { "shell.destination.\(accessibilityName)" }
  /// Its sidebar row.
  public var sidebarAccessibilityID: String { "shell.sidebar.\(accessibilityName)" }
  /// A link to it from another screen (iPhone Saved list).
  public var linkAccessibilityID: String { "shell.link.\(accessibilityName)" }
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
