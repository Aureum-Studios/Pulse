/// The unread filter every list offers (story 89).
public enum ItemListFilter: String, CaseIterable, Hashable, Sendable {
  case all
  case unread

  public func apply(to rows: [ItemRow]) -> [ItemRow] {
    switch self {
    case .all: rows
    case .unread: rows.filter { !$0.isRead }
    }
  }

  public var title: String {
    switch self {
    case .all: ItemActionsCopy.filterAll
    case .unread: ItemActionsCopy.filterUnread
    }
  }
}
