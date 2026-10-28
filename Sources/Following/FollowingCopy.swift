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

  // Feed screen (stories 51–57).
  public static var untitled: String { localized("Untitled") }
  public static var markAllRead: String { localized("Mark All Read") }
  public static var retryNow: String { localized("Retry Now") }
  public static var noItems: String { localized("No Items") }
  public static var noItemsMessage: String { localized("This feed has nothing yet.") }
  public static var noUnreadItems: String { localized("No Unread Items") }
  public static var noUnreadItemsMessage: String { localized("You’re all caught up.") }
  public static var unreadState: String { localized("Unread") }
  public static var more: String { localized("More") }
  public static var rename: String { localized("Rename…") }
  public static var renameTitle: String { localized("Rename Feed") }
  public static var renameMessage: String { localized("Leave it empty to use the feed’s own name.") }
  public static var name: String { localized("Name") }
  public static var save: String { localized("Save") }
  public static var cancel: String { localized("Cancel") }
  public static var couldNotSave: String { localized("Couldn’t Save the Change") }
  public static var ok: String { localized("OK") }

  // Unsubscribe and multi-select (stories 22, 57).
  public static var unsubscribe: String { localized("Unsubscribe") }
  public static var unsubscribeEllipsis: String { localized("Unsubscribe…") }
  public static var unsubscribeMessage: String {
    localized("Its items leave Pulse. Starred and Read Later items stay in Saved.")
  }
  public static func unsubscribeTitle(_ feedTitle: String) -> String {
    localized("Unsubscribe from “\(feedTitle)”?")
  }
  public static func unsubscribeTitle(count: Int) -> String {
    localized("Unsubscribe from \(count) feeds?")
  }
  public static func unsubscribeConfirm(count: Int) -> String {
    localized("Unsubscribe from \(count) Feeds")
  }
  public static var select: String { localized("Select") }
  public static var done: String { localized("Done") }
  public static var selectAll: String { localized("Select All") }
  public static var deselectAll: String { localized("Deselect All") }
  public static func selected(_ count: Int) -> String { localized("\(count) Selected") }
  public static var selectedState: String { localized("Selected") }

  public static func title(for filter: FeedDetailFilter) -> String {
    switch filter {
    case .all: localized("All")
    case .unread: localized("Unread")
    }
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

  public static let select = "following.select"
  public static let selectAll = "following.selectAll"
  public static let unsubscribeSelected = "following.unsubscribeSelected"
  public static let confirmUnsubscribe = "following.confirmUnsubscribe"

  // Feed screen.
  public static let filter = "feed.filter"
  public static let markAllRead = "feed.markAllRead"
  public static let lastUpdated = "feed.lastUpdated"
  public static let problem = "feed.problem"
  public static let retry = "feed.retry"
  public static let more = "feed.more"
  public static let rename = "feed.rename"
  public static let renameField = "feed.rename.field"
  public static let unsubscribe = "feed.unsubscribe"
  public static func item(_ itemID: String) -> String { "feed.item.\(itemID)" }
}
