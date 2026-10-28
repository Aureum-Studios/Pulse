/// One item as a list row sees it: identity plus the three flags a row can toggle (AUR-52).
///
/// `isRead` is the *effective* read state (explicit state combined with mark-all-read watermarks),
/// so a swipe offers the opposite of what the row shows. Hidden items never reach a list, so there is
/// no `isHidden` here.
public struct ItemRow: Identifiable, Hashable, Sendable {
  public let id: String
  public var isRead: Bool
  public var isStarred: Bool
  public var isSavedForLater: Bool

  public init(id: String, isRead: Bool, isStarred: Bool, isSavedForLater: Bool) {
    self.id = id
    self.isRead = isRead
    self.isStarred = isStarred
    self.isSavedForLater = isSavedForLater
  }
}
