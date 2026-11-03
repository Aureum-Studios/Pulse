import Foundation
import WidgetBridge

/// Today widget copy (AUR-56). Never asks the user to quit, relaunch or restart Pulse (Osniel's
/// rule); the app refreshes and reloads the widget on its own. `NSLocalizedString` against
/// `Bundle.main` (as `LibraryLoadErrorCopy`), so it builds on Linux; the default values show until
/// AUR-80 adds the widget's strings to a catalog.
public enum TodayWidgetCopy {
  public static var displayName: String {
    NSLocalizedString("widget.today.name", value: "Today", comment: "Widget gallery: Today widget name")
  }

  public static var description: String {
    NSLocalizedString(
      "widget.today.description", value: "Today’s top stories from your feeds.",
      comment: "Widget gallery: Today widget description")
  }

  /// No snapshot yet (the app hasn't composed Today since install) or one this widget can't read.
  public static var noSnapshot: String {
    NSLocalizedString(
      "widget.today.empty.noSnapshot", value: "Today’s stories appear here after Pulse refreshes your feeds.",
      comment: "Today widget: nothing composed yet")
  }

  public static var untitled: String {
    NSLocalizedString("widget.today.untitled", value: "Untitled", comment: "Today widget: an article with no title")
  }

  public static func message(for state: TodayWidgetEmptyState) -> String {
    switch state {
    case .noFeeds:
      NSLocalizedString(
        "widget.today.empty.noFeeds", value: "Follow feeds in Pulse to see stories here.",
        comment: "Today widget: no feeds yet")
    case .noItems:
      NSLocalizedString(
        "widget.today.empty.noItems", value: "No stories yet. New ones appear here as your feeds update.",
        comment: "Today widget: feeds have no items")
    case .allCaughtUp:
      NSLocalizedString(
        "widget.today.empty.allCaughtUp", value: "You’re all caught up.", comment: "Today widget: everything read")
    }
  }

  static let sampleSource = "Pulse"
  static var sampleTitles: [String] {
    [
      "A morning briefing from the feeds you follow",
      "The story everyone is reading today",
      "What changed this week",
      "A long read for later",
      "Notes from the field",
      "One more thing",
    ]
  }

  /// Every user-facing string, for the no-restart-wording test.
  public static var allMessages: [String] {
    [displayName, description, noSnapshot, untitled] + TodayWidgetEmptyState.allCases.map(message(for:))
  }
}
