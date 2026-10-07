import Foundation
import SwiftData

/// Per-item read/star/save/hidden flags kept separate from Item content for cheap sync.
@Model
public final class ItemState {
  /// Matches `Item.id` — string FK so state syncs without Item content.
  @Attribute(.unique) public var itemID: String

  public var isRead: Bool
  public var readChangedAt: Date?

  public var isStarred: Bool
  public var starredChangedAt: Date?

  public var isSavedForLater: Bool
  public var savedForLaterChangedAt: Date?

  public var isHidden: Bool
  public var hiddenChangedAt: Date?

  public init(
    itemID: String,
    isRead: Bool = false,
    readChangedAt: Date? = nil,
    isStarred: Bool = false,
    starredChangedAt: Date? = nil,
    isSavedForLater: Bool = false,
    savedForLaterChangedAt: Date? = nil,
    isHidden: Bool = false,
    hiddenChangedAt: Date? = nil
  ) {
    self.itemID = itemID
    self.isRead = isRead
    self.readChangedAt = readChangedAt
    self.isStarred = isStarred
    self.starredChangedAt = starredChangedAt
    self.isSavedForLater = isSavedForLater
    self.savedForLaterChangedAt = savedForLaterChangedAt
    self.isHidden = isHidden
    self.hiddenChangedAt = hiddenChangedAt
  }

  public func markRead(_ value: Bool = true, at date: Date = .now) {
    isRead = value
    readChangedAt = date
  }

  public func markStarred(_ value: Bool = true, at date: Date = .now) {
    isStarred = value
    starredChangedAt = date
  }

  public func markSavedForLater(_ value: Bool = true, at date: Date = .now) {
    isSavedForLater = value
    savedForLaterChangedAt = date
  }

  public func markHidden(_ value: Bool = true, at date: Date = .now) {
    isHidden = value
    hiddenChangedAt = date
  }
}
