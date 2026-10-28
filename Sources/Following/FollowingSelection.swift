import Foundation

/// The grid's multi-select (story 57).
public enum FollowingSelection {
  /// The selection without feeds that are gone (unsubscribed elsewhere, or by sync).
  public static func pruned(_ selection: Set<String>, to feeds: [FollowingFeed]) -> Set<String> {
    selection.intersection(feeds.map(\.id))
  }

  /// Every feed in the grid when not all are selected; none when all are (Select All / Deselect All).
  public static func toggledAll(_ selection: Set<String>, in feeds: [FollowingFeed]) -> Set<String> {
    let all = Set(feeds.map(\.id))
    return selection.isSuperset(of: all) ? [] : all
  }
}
