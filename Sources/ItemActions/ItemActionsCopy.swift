import Foundation

/// User-facing copy for list actions (AUR-52). Pure Foundation so it tests on Linux; strings go
/// through `String(localized:)` on Apple platforms.
public enum ItemActionsCopy {
  public static var markRead: String { localized("Mark as Read") }
  public static var markUnread: String { localized("Mark as Unread") }
  public static var star: String { localized("Star") }
  public static var unstar: String { localized("Unstar") }
  public static var save: String { localized("Save for Later") }
  public static var unsave: String { localized("Remove from Saved") }
  public static var hide: String { localized("Hide") }

  public static var select: String { localized("Select") }
  public static var done: String { localized("Done") }
  public static var selectAll: String { localized("Select All") }
  public static var deselectAll: String { localized("Deselect All") }
  public static var cancel: String { localized("Cancel") }

  public static var filterAll: String { localized("All") }
  public static var filterUnread: String { localized("Unread") }
  public static var filterLabel: String { localized("Show") }

  // Row state, read out by VoiceOver.
  public static var readState: String { localized("read") }
  public static var unreadState: String { localized("unread") }
  public static var starredState: String { localized("starred") }
  public static var savedState: String { localized("saved") }

  public static var emptyAll: String { localized("No articles") }
  public static var emptyUnread: String { localized("No unread articles") }

  public static func selectedCount(_ count: Int) -> String {
    count == 1 ? localized("1 selected") : localized("\(count) selected")
  }

  public static func hideConfirmationTitle(count: Int) -> String {
    count == 1 ? localized("Hide 1 article?") : localized("Hide \(count) articles?")
  }

  /// Hiding is "delete" for items (story 91): the feed stays subscribed.
  public static var hideConfirmationMessage: String {
    localized("Hidden articles leave all your lists. Your subscriptions don’t change.")
  }

  public static func hideConfirmButton(count: Int) -> String {
    count == 1 ? localized("Hide Article") : localized("Hide \(count) Articles")
  }

  public static func failure(count: Int) -> String {
    count == 1
      ? localized("Couldn’t update 1 article. Try again.")
      : localized("Couldn’t update \(count) articles. Try again.")
  }

  #if canImport(Darwin)
  private static func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key)
  }
  #else
  // swift-corelibs Foundation has no String(localized:); the key is the English source text.
  private static func localized(_ key: String) -> String { key }
  #endif
}
