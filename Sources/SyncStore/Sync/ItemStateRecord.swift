import Foundation

/// Just enough about an item for another device to list it under Starred / Read Later and
/// re-fetch it: identity (carried by the owning ``ItemStateRecord``), feed, title, link, dates and
/// a short summary. Never the content HTML, author or image.
///
/// A reference always names its feed (`feedURL` is required): an item that no longer knows its
/// feed (e.g. kept after an unsubscribe) cannot produce a reference, so it can never publish a
/// weaker one.
public struct ItemReference: Codable, Sendable, Equatable {
  /// Summaries longer than this are dropped rather than truncated (truncating HTML could leave
  /// broken markup); the receiving device re-fetches the item for full content anyway.
  public static let maximumSummaryLength = 500

  public let feedURL: String
  public let title: String?
  public let link: String?
  public let published: Date?
  public let updatedAt: Date?
  public let summary: String?

  public init(
    feedURL: String,
    title: String?,
    link: String?,
    published: Date?,
    updatedAt: Date?,
    summary: String?
  ) {
    self.feedURL = feedURL
    self.title = title
    self.link = link
    self.published = published
    self.updatedAt = updatedAt
    self.summary = summary.flatMap { $0.count <= Self.maximumSummaryLength ? $0 : nil }
  }
}

/// Read / starred / saved-for-later / hidden state for one item, keyed by `Item.id` (which already
/// embeds the feed identity), without any item content.
///
/// Only explicitly written state syncs: an item whose flags were never set or changed has no record
/// at all. An explicit write of a default value (mark-unread on an item that was never read, which
/// records `readChangedAt`) is a real write and does produce a record. Once a record exists,
/// clearing a flag is an ordinary newer write so the change propagates.
///
/// `reference` lets other devices list a starred/saved item before (or without) fetching it, and
/// is what keeps the item listable after its feed is unsubscribed (story 64). It is **write-once**:
/// set from the first device that has the item locally while it is kept, then never re-captured
/// from local `Item` copies (devices' fetched copies legitimately differ, and re-capturing them
/// would ping-pong forever) and never cleared. Concurrent first writes resolve by LWW and then
/// stop changing.
public struct ItemStateRecord: Codable, Sendable, Equatable {
  public let itemID: String
  public private(set) var isRead: LWWRegister<Bool>
  public private(set) var isStarred: LWWRegister<Bool>
  public private(set) var isSavedForLater: LWWRegister<Bool>
  public private(set) var isHidden: LWWRegister<Bool>
  public private(set) var reference: LWWRegister<ItemReference?>

  /// A flag value plus when the model says it changed (stamps use it when present).
  public struct Flag: Equatable, Sendable {
    public var value: Bool
    public var changedAt: Date?

    public init(_ value: Bool, changedAt: Date? = nil) {
      self.value = value
      self.changedAt = changedAt
    }
  }

  /// Local values of an `ItemState` row. `reference == nil` means "nothing to offer" (not
  /// starred/saved, or the item isn't stored here with its feed); it never clears a reference.
  public struct Values: Equatable, Sendable {
    public var isRead: Flag
    public var isStarred: Flag
    public var isSavedForLater: Flag
    public var isHidden: Flag
    public var reference: ItemReference?

    public init(
      isRead: Flag = Flag(false),
      isStarred: Flag = Flag(false),
      isSavedForLater: Flag = Flag(false),
      isHidden: Flag = Flag(false),
      reference: ItemReference? = nil
    ) {
      self.isRead = isRead
      self.isStarred = isStarred
      self.isSavedForLater = isSavedForLater
      self.isHidden = isHidden
      self.reference = reference
    }
  }

  public static func baseline(itemID: String) -> ItemStateRecord {
    ItemStateRecord(
      itemID: itemID,
      isRead: .baseline(false),
      isStarred: .baseline(false),
      isSavedForLater: .baseline(false),
      isHidden: .baseline(false),
      reference: .baseline(nil)
    )
  }

  /// Starred or saved: the item must stay listable on every device.
  public var isKept: Bool { isStarred.value || isSavedForLater.value }

  func merged(with other: ItemStateRecord) -> ItemStateRecord {
    var result = self
    result.isRead = isRead.merged(with: other.isRead)
    result.isStarred = isStarred.merged(with: other.isStarred)
    result.isSavedForLater = isSavedForLater.merged(with: other.isSavedForLater)
    result.isHidden = isHidden.merged(with: other.isHidden)
    result.reference = reference.merged(with: other.reference)
    return result
  }

  func writing(_ local: Values, using stamper: SyncStamper) -> ItemStateRecord {
    var result = self
    result.isRead = isRead.writing(local.isRead.value, observedAt: local.isRead.changedAt, using: stamper)
    result.isStarred = isStarred.writing(
      local.isStarred.value, observedAt: local.isStarred.changedAt, using: stamper)
    result.isSavedForLater = isSavedForLater.writing(
      local.isSavedForLater.value, observedAt: local.isSavedForLater.changedAt, using: stamper)
    result.isHidden = isHidden.writing(local.isHidden.value, observedAt: local.isHidden.changedAt, using: stamper)
    if reference.value == nil, let localReference = local.reference {
      result.reference = reference.writing(localReference, using: stamper)
    }
    return result
  }
}
