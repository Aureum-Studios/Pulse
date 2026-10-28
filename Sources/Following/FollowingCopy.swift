import FeedHealth
import Foundation
import RefreshPresentation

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

  /// The tile's accessibility value: unread count, then the health flag when there is one.
  public static func tileValue(unread count: Int, problem: FollowingProblem?) -> String {
    guard problem != nil else { return unread(count) }
    return "\(unread(count)), \(notUpdating)"
  }

  /// Health flag (story 20): the feed failed often enough for the refresh banner.
  public static var notUpdating: String { localized("Not updating") }

  /// What went wrong, for the feed detail's banner.
  public static func problemMessage(_ problem: FollowingProblem) -> String {
    let reason = problemReason(problem.lastErrorClass)
    return localized("The last \(problem.consecutiveFailures) updates failed: \(reason).")
  }

  static func problemReason(_ errorClass: FeedFailureClass?) -> String {
    switch errorClass {
    case .dns: localized("the server couldn’t be found")
    case .tls: localized("a secure connection couldn’t be made")
    case .timeout: localized("the server took too long to respond")
    case .httpStatus(let status): localized("the server returned error \(status)")
    case .parse: localized("the feed couldn’t be read")
    case .other, nil: localized("an unknown error")
    }
  }

  /// Story 21: when the feed last updated successfully.
  public static func lastUpdated(_ date: Date?, now: Date, locale: Locale = .autoupdatingCurrent) -> String {
    let when = RefreshSettingsCopy.lastRefreshed(date, now: now, locale: locale)
    return localized("Updated: \(when)")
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
  /// The health flag drawn on a tile (story 20).
  public static func health(_ feedID: String) -> String { "following.tile.\(feedID).health" }
  public static func sortOption(_ sort: FollowingSort) -> String { "following.sort.\(sort.rawValue)" }
}
