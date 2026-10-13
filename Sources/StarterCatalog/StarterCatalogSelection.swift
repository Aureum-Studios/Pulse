import Foundation

/// Onboarding selection state: multi-category select, per-category preview, and the
/// de-duplicated list of feeds to subscribe. Pure value type; UI (AUR-42) owns presentation.
public struct StarterCatalogSelection: Equatable, Sendable {
  public let catalog: StarterCatalog
  /// Selected category ids, kept in catalog order.
  public private(set) var selectedCategoryIDs: [StarterCategory.ID] = []
  /// Individual feeds the user unticked while previewing (keyed by normalized `StarterFeed.id`).
  /// Unticking is **global**: a feed listed in several categories is excluded from all of them.
  public private(set) var excludedFeedIDs: Set<StarterFeed.ID> = []

  public init(catalog: StarterCatalog) {
    self.catalog = catalog
  }

  public func isSelected(_ categoryID: StarterCategory.ID) -> Bool {
    selectedCategoryIDs.contains(categoryID)
  }

  public mutating func toggle(_ categoryID: StarterCategory.ID) {
    isSelected(categoryID) ? deselect(categoryID) : select(categoryID)
  }

  public mutating func select(_ categoryID: StarterCategory.ID) {
    guard catalog.category(id: categoryID) != nil, !isSelected(categoryID) else { return }
    let order = catalog.categories.map(\.id)
    selectedCategoryIDs = order.filter { $0 == categoryID || selectedCategoryIDs.contains($0) }
  }

  public mutating func deselect(_ categoryID: StarterCategory.ID) {
    selectedCategoryIDs.removeAll { $0 == categoryID }
  }

  /// Feeds in a category, for previewing before subscribing (selected or not).
  public func preview(_ categoryID: StarterCategory.ID) -> [StarterFeed] {
    catalog.category(id: categoryID)?.feeds ?? []
  }

  public func isIncluded(_ feed: StarterFeed) -> Bool {
    !excludedFeedIDs.contains(feed.id)
  }

  public mutating func setIncluded(_ included: Bool, feed: StarterFeed) {
    if included { excludedFeedIDs.remove(feed.id) } else { excludedFeedIDs.insert(feed.id) }
  }

  /// Feeds to subscribe: selected categories in catalog order, excluded feeds removed,
  /// a feed listed in several selected categories appears once (first occurrence).
  public var feedsToSubscribe: [StarterFeed] {
    var seen = Set<StarterFeed.ID>()
    return selectedCategoryIDs
      .flatMap(preview)
      .filter { isIncluded($0) && seen.insert($0.id).inserted }
  }
}
