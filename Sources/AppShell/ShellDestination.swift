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
  /// One feed's items (`SyncStore.Feed.normalizedURL`), pushed from a Following grid (AUR-49).
  case feed(id: String)
  /// The Saved area as a whole (iPhone Saved tab root listing Starred and Read Later): the umbrella,
  /// not SyncStore's `isSavedForLater`. Its sidebar row is the area's first (`ShellSidebar.row(for:)`).
  case saved
  /// Starred items (SyncStore `ItemState.isStarred`).
  case starred
  /// Read Later: SyncStore `ItemState.isSavedForLater`.
  case readLater
  case settings

  public var tab: ShellTab {
    switch self {
    case .today: .today
    case .following, .folder, .feed: .following
    case .saved, .starred, .readLater: .saved
    case .settings: .settings
    }
  }

  /// Whether the sidebar can select this: a row, or a tab root it maps to a row (`.saved` shows
  /// as Starred, `ShellSidebar.row(for:)`). A pushed-only screen (`.feed`, AUR-50's reader later)
  /// isn't: it sits on a stack above `owningRow`.
  public var isSidebarRow: Bool {
    switch self {
    case .feed: false
    case .today, .following, .folder, .saved, .starred, .readLater, .settings: true
    }
  }

  /// The row a destination is shown under: itself for a row, else its tab's root (a feed opened
  /// without a grid sits over All Following).
  public var owningRow: ShellDestination { isSidebarRow ? self : tab.root }

  public func title(folders: [ShellFolder]) -> String {
    switch self {
    case .today: ShellCopy.today
    case .following: ShellCopy.allFollowing
    case .folder(let id): folders.first { $0.id == id }?.name ?? ShellCopy.folder
    // The feed screen titles itself with the feed's name.
    case .feed: ShellCopy.feed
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
    case .feed: "dot.radiowaves.up.forward"
    case .saved: "bookmark"
    case .starred: "star"
    case .readLater: "bookmark"
    case .settings: "gear"
    }
  }

  /// Stable name inside identifiers (`folder.<id>` for folders, `feed.<id>` for feeds).
  public var accessibilityName: String {
    switch self {
    case .today: "today"
    case .following: "following"
    case .folder(let id): "folder.\(id)"
    case .feed(let id): "feed.\(id)"
    case .saved: "saved"
    case .starred: "starred"
    case .readLater: "readLater"
    case .settings: "settings"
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
