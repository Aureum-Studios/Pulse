import Foundation

/// Following labels (AUR-49). `String(localized:)` on Apple platforms; the key is the English text.
public enum FollowingCopy {
  public static var notInAFolder: String { localized("Not in a Folder") }
  public static var sort: String { localized("Sort") }
  public static var sortByName: String { localized("Name") }
  public static var sortByFolder: String { localized("Folder") }
  public static var noFeeds: String { localized("No Feeds") }
  public static var noFeedsMessage: String { localized("Feeds you follow appear here.") }

  public static func title(for sort: FollowingSort) -> String {
    switch sort {
    case .name: sortByName
    case .folder: sortByFolder
    }
  }

  /// The tile's unread count as VoiceOver reads it (and the UI journey checks it).
  public static func unread(_ count: Int) -> String {
    count == 1 ? localized("1 unread") : localized("\(count) unread")
  }

  #if canImport(Darwin)
  static func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key)
  }
  #else
  // swift-corelibs Foundation has no String(localized:); the key is the English source text.
  static func localized(_ key: String) -> String { key }
  #endif
}

/// UI-test identifiers (AUR-49). Never spoken, so not localized. The grid itself keeps the
/// shell's `ShellDestination.accessibilityID` (`shell.destination.following` / `folder.<id>`).
public enum FollowingAccessibilityID {
  public static func tile(_ feedID: String) -> String { "following.tile.\(feedID)" }
  public static func section(_ sectionID: String) -> String { "following.section.\(sectionID)" }
  public static let sort = "following.sort"
  public static func sortOption(_ sort: FollowingSort) -> String { "following.sort.\(sort.rawValue)" }
}
