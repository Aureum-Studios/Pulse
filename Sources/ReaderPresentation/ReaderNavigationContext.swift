// TDD stub (AUR-34): API only, behavior lands in the next commit.
public indirect enum ReaderNavigationSource: Hashable, Sendable {
  case today, feed(String), folder(String), starred, readLater
  case filtered(base: ReaderNavigationSource, filter: String)
  public var base: ReaderNavigationSource { self }
}

public struct ReaderNavigationContext<ID: Hashable & Sendable>: Hashable, Sendable {
  public let source: ReaderNavigationSource
  public let orderedItemIDs: [ID]
  public let currentItemID: ID
  public init?(source: ReaderNavigationSource, orderedItemIDs: [ID], openedItemID: ID) {
    guard orderedItemIDs.contains(openedItemID) else { return nil }
    self.source = source; self.orderedItemIDs = orderedItemIDs; self.currentItemID = openedItemID
  }
  public var position: Int? { nil }
  public var count: Int { 0 }
  public var nextItemID: ID? { nil }
  public var previousItemID: ID? { nil }
  public var canGoNext: Bool { false }
  public var canGoPrevious: Bool { false }
  public func advanced() -> Self? { nil }
  public func retreated() -> Self? { nil }
  public func moving(to id: ID) -> Self? { nil }
  public func refreshed(with ids: [ID]) -> Self { self }
}
