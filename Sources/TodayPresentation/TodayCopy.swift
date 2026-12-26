import Foundation
import TodayComposer

/// Today screen copy (AUR-48). Resolved from `Bundle.main`, so the app's String Catalog
/// (`Apps/Pulse/Localizable.xcstrings`) carries every `today.*` key (pinned by
/// `TodayStringCatalogTests`). Recovery is always a refresh or Try Again, never a relaunch.
public enum TodayCopy {
  public static var loadingTitle: String {
    NSLocalizedString("today.loading.title", value: "Getting your stories…", comment: "Today: loading, e.g. while the feeds just added are fetched")
  }

  /// How to refresh on this platform: shown under the loading and empty states.
  public static var refreshHint: String {
    #if os(macOS)
    NSLocalizedString("today.hint.refreshCommand", value: "Choose Refresh or press ⌘R to check for new stories.", comment: "Today (Mac): how to refresh")
    #else
    NSLocalizedString("today.hint.pull", value: "Pull down to check for new stories.", comment: "Today (iPhone/iPad): how to refresh")
    #endif
  }

  public static var addFeeds: String {
    NSLocalizedString("today.empty.addFeeds", value: "Add Feeds", comment: "Today empty state: opens the ways to add feeds")
  }

  public static var refresh: String {
    NSLocalizedString("today.refresh", value: "Refresh", comment: "Today (Mac): toolbar button that refreshes every feed")
  }

  public static var failedTitle: String {
    NSLocalizedString("today.failed.title", value: "Today Couldn’t Load", comment: "Today: the library couldn't be read")
  }

  public static var failedMessage: String {
    NSLocalizedString("today.failed.message", value: "Your stories are safe. Try again, or refresh.", comment: "Today: read failure explanation")
  }

  /// The failed-refresh banner when every feed failed (AUR-48 PQ2).
  public static var refreshFailedMessage: String {
    NSLocalizedString(
      "today.refreshFailed.all", value: "Couldn’t refresh your feeds. Check your connection and try again.",
      comment: "Today banner: a pull-to-refresh where every feed failed")
  }

  /// The failed-refresh banner when some feeds failed: plural in the catalog (AUR-48 PQ2).
  public static func refreshPartlyFailedMessage(failed: Int) -> String {
    String.localizedStringWithFormat(
      NSLocalizedString(
        "today.refreshFailed.some", value: "%lld feeds couldn’t refresh. Try again in a moment.",
        comment: "Today banner: a pull-to-refresh where some feeds failed; the number of failed feeds"),
      failed)
  }

  public static var tryAgain: String {
    NSLocalizedString("today.failed.tryAgain", value: "Try Again", comment: "Today: reads the library again")
  }

  public static var untitled: String {
    NSLocalizedString("today.card.untitled", value: "Untitled", comment: "Today card: story with no title")
  }

  /// VoiceOver value of a card: the unread dot and the dimming of read cards are visual only.
  public static func readState(isUnread: Bool) -> String {
    isUnread
      ? NSLocalizedString("today.card.unread", value: "Unread", comment: "Today card, VoiceOver value: story not read yet")
      : NSLocalizedString("today.card.read", value: "Read", comment: "Today card, VoiceOver value: story already read")
  }

  /// The new-stories pill. Plural variations in the String Catalog pick the form ("1 new story");
  /// the default here is the `other` form.
  public static func newStories(_ count: Int) -> String {
    String.localizedStringWithFormat(
      NSLocalizedString("today.newStories", value: "%lld new stories", comment: "Today: pill, how many stories arrived while scrolled"),
      count)
  }

  /// Under a capped section: how many more it holds (all of them are in Following). Plural
  /// variations in the String Catalog.
  public static func moreInSection(_ count: Int) -> String {
    String.localizedStringWithFormat(
      NSLocalizedString("today.section.more", value: "+%lld more in Following", comment: "Today: cards a section didn't show"),
      count)
  }

  public static func sectionTitle(_ kind: TodaySectionKind) -> String {
    switch kind {
    case .time(let bucket): bucketTitle(bucket)
    case .folder(_, let name): name
    case .unfiled: NSLocalizedString("today.section.unfiled", value: "Other Feeds", comment: "Today: section of feeds in no folder")
    case .timeAndFolder(let bucket, let folder):
      String.localizedStringWithFormat(
        NSLocalizedString("today.section.timeAndFolder", value: "%1$@ · %2$@", comment: "Today: time bucket · folder"),
        bucketTitle(bucket), sectionTitle(folder))
    }
  }

  private static func bucketTitle(_ bucket: TodayTimeBucket) -> String {
    switch bucket {
    case .lastHour: NSLocalizedString("today.section.lastHour", value: "Last Hour", comment: "Today section")
    case .earlierToday: NSLocalizedString("today.section.earlierToday", value: "Earlier Today", comment: "Today section")
    case .yesterday: NSLocalizedString("today.section.yesterday", value: "Yesterday", comment: "Today section")
    case .thisWeek: NSLocalizedString("today.section.thisWeek", value: "This Week", comment: "Today section")
    case .older: NSLocalizedString("today.section.older", value: "Older", comment: "Today section")
    }
  }

  static func emptyTitle(_ state: TodayEmptyState) -> String {
    switch state {
    case .noFeeds: NSLocalizedString("today.empty.noFeeds.title", value: "No Feeds Yet", comment: "Today: no subscriptions")
    case .noItems: NSLocalizedString("today.empty.noItems.title", value: "No New Stories", comment: "Today: feeds, but nothing recent")
    case .allCaughtUp: NSLocalizedString("today.empty.allCaughtUp.title", value: "You’re All Caught Up", comment: "Today: everything recent is read")
    }
  }

  static func emptyMessage(_ state: TodayEmptyState) -> String {
    switch state {
    case .noFeeds:
      NSLocalizedString("today.empty.noFeeds.message", value: "Add a few feeds and their latest stories show up here.", comment: "Today: no subscriptions")
    case .noItems:
      NSLocalizedString("today.empty.noItems.message", value: "Nothing new arrived lately. Feeds you just added show up after the next refresh.", comment: "Today: feeds, but nothing recent")
    case .allCaughtUp:
      NSLocalizedString("today.empty.allCaughtUp.message", value: "You’ve read everything from the last few days.", comment: "Today: everything recent is read")
    }
  }
}
