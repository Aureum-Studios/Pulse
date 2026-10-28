import Foundation

/// What the unsubscribe confirmation asks (stories 22, 57): one feed by name, several by count.
/// Nothing is removed until the user confirms. Starred and Read Later items stay in Saved
/// (`SyncStore.FeedUnsubscription`), and the message says so.
public struct UnsubscribeConfirmation: Hashable, Identifiable, Sendable {
  /// Sorted, so the same choice is the same confirmation.
  public let feedIDs: [String]
  public let title: String
  public let message: String
  public let confirmLabel: String

  public var id: [String] { feedIDs }

  /// `nil` for no feeds: nothing to confirm.
  public init?(feeds: [FollowingFeed]) {
    let unique = Dictionary(feeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    guard !unique.isEmpty else { return nil }
    feedIDs = unique.keys.sorted()
    if unique.count == 1, let feed = unique.values.first {
      title = FollowingCopy.unsubscribeTitle(feed.title)
      confirmLabel = FollowingCopy.unsubscribe
    } else {
      title = FollowingCopy.unsubscribeTitle(count: unique.count)
      confirmLabel = FollowingCopy.unsubscribeConfirm(count: unique.count)
    }
    message = FollowingCopy.unsubscribeMessage
  }
}
