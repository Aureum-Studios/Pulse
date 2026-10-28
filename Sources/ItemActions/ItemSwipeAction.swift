/// Row swipes (story 88): toggle read, star, save. Each offers the opposite of the row's state.
public enum ItemSwipeAction: String, CaseIterable, Hashable, Sendable {
  case toggleRead
  case toggleStar
  case toggleSave

  /// Leading edge: read; trailing edge: star then save (outermost first).
  public static let leading: [ItemSwipeAction] = [.toggleRead]
  public static let trailing: [ItemSwipeAction] = [.toggleStar, .toggleSave]

  public func title(for row: ItemRow) -> String {
    switch self {
    case .toggleRead: row.isRead ? ItemActionsCopy.markUnread : ItemActionsCopy.markRead
    case .toggleStar: row.isStarred ? ItemActionsCopy.unstar : ItemActionsCopy.star
    case .toggleSave: row.isSavedForLater ? ItemActionsCopy.unsave : ItemActionsCopy.save
    }
  }

  /// SF Symbol for the action the swipe would perform.
  public func systemImage(for row: ItemRow) -> String {
    switch self {
    case .toggleRead: row.isRead ? "envelope.badge" : "envelope.open"
    case .toggleStar: row.isStarred ? "star.slash" : "star"
    case .toggleSave: row.isSavedForLater ? "bookmark.slash" : "bookmark"
    }
  }

  public var accessibilityID: String { "itemList.swipe.\(rawValue)" }

  /// The edit this swipe makes on `row`.
  func edit(for row: ItemRow) -> ItemEdit {
    switch self {
    case .toggleRead: .read(!row.isRead)
    case .toggleStar: .starred(!row.isStarred)
    case .toggleSave: .savedForLater(!row.isSavedForLater)
    }
  }
}

/// A single flag change on one item.
enum ItemEdit: Hashable, Sendable {
  case read(Bool)
  case starred(Bool)
  case savedForLater(Bool)
  case hidden(Bool)

  /// Whether `row` already has this value (the edit would be a no-op).
  func isSatisfied(by row: ItemRow) -> Bool {
    switch self {
    case .read(let value): row.isRead == value
    case .starred(let value): row.isStarred == value
    case .savedForLater(let value): row.isSavedForLater == value
    case .hidden(let value): !value  // rows in a list are never hidden
    }
  }
}
