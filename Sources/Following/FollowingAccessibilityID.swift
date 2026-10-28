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
