/// Bulk actions on a multi-selection (stories 86, 87, 91).
///
/// Star and save toggle as a group: when every selected row already has the flag the action
/// removes it, otherwise it sets it on the rows that lack it. Hide ("delete") removes items from
/// lists without unsubscribing and is the one destructive action, so it asks for confirmation.
public enum ItemBulkAction: String, CaseIterable, Hashable, Sendable {
  case star
  case save
  case hide

  public var requiresConfirmation: Bool { self == .hide }

  public var accessibilityID: String { "itemList.bulk.\(rawValue)" }

  public func title(for selected: [ItemRow]) -> String {
    switch self {
    case .star: removes(from: selected) ? ItemActionsCopy.unstar : ItemActionsCopy.star
    case .save: removes(from: selected) ? ItemActionsCopy.unsave : ItemActionsCopy.save
    case .hide: ItemActionsCopy.hide
    }
  }

  public func systemImage(for selected: [ItemRow]) -> String {
    switch self {
    case .star: removes(from: selected) ? "star.slash" : "star"
    case .save: removes(from: selected) ? "bookmark.slash" : "bookmark"
    case .hide: "eye.slash"
    }
  }

  /// True when the toggle would clear the flag (every selected row has it).
  func removes(from selected: [ItemRow]) -> Bool {
    switch self {
    case .star: !selected.isEmpty && selected.allSatisfy(\.isStarred)
    case .save: !selected.isEmpty && selected.allSatisfy(\.isSavedForLater)
    case .hide: false
    }
  }

  func edit(for selected: [ItemRow]) -> ItemEdit {
    switch self {
    case .star: .starred(!removes(from: selected))
    case .save: .savedForLater(!removes(from: selected))
    case .hide: .hidden(true)
    }
  }
}

/// A destructive bulk action waiting for the user to confirm (shown as a confirmation dialog).
public struct ItemBulkConfirmation: Hashable, Sendable {
  public let action: ItemBulkAction
  public let itemIDs: [String]
  /// Whether it was requested for the selection (which then ends) rather than from a context menu.
  let isSelection: Bool

  public var title: String { ItemActionsCopy.hideConfirmationTitle(count: itemIDs.count) }
  public var message: String { ItemActionsCopy.hideConfirmationMessage }
  public var confirmTitle: String { ItemActionsCopy.hideConfirmButton(count: itemIDs.count) }
}
