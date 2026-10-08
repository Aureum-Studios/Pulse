import Foundation
import SwiftData

/// Outcome of a retention pass or cache clear.
public struct ContentRetentionResult: Equatable, Sendable {
  /// IDs of items demoted from `.full` to `.referenceOnly`, sorted ascending.
  public var demotedItemIDs: [String]

  public init(demotedItemIDs: [String] = []) {
    self.demotedItemIDs = demotedItemIDs
  }
}

/// Local content retention: 30-day full-content window, starred/saved exemption,
/// storage-pressure override, user-initiated cache clear, and cache size metric.
///
/// Invariants: never deletes `Item`, `ItemState`, `Feed`, or `Folder` rows. Demotion only
/// clears heavy fields (`contentHTML`, `imageURL`) and keeps identity, title, link, author,
/// dates, summary, and feed. Only `.full` items are considered, so passes are idempotent.
@MainActor
public enum ContentRetention {
  /// Full content is kept for 30 days (age strictly greater than this is expired).
  public static let fullContentWindow: TimeInterval = 30 * 24 * 3600

  /// Retention pass — run on launch and after refresh.
  ///
  /// Demotes items older than ``fullContentWindow`` relative to `now`. Age basis is
  /// `published ?? updated`; items with neither date are treated as not expired.
  /// Starred / saved-for-later items are exempt unless `storagePressure` is true.
  /// - Parameter now: injected clock value (tests pass a fixed date).
  @discardableResult
  public static func run(
    in context: ModelContext,
    now: Date = .now,
    storagePressure: Bool = false
  ) throws -> ContentRetentionResult {
    let cutoff = now.addingTimeInterval(-fullContentWindow)
    return try demote(in: context, storagePressure: storagePressure) { item in
      guard let date = item.published ?? item.updated else { return false }
      return date < cutoff
    }
  }

  /// User-initiated "Clear cache": strips full content from every item regardless of age.
  /// Starred / saved items keep content unless `storagePressure` is true (same exemption rule
  /// as ``run(in:now:storagePressure:)``). Subscriptions and `ItemState` are never touched.
  @discardableResult
  public static func clearCache(
    in context: ModelContext,
    storagePressure: Bool = false
  ) throws -> ContentRetentionResult {
    try demote(in: context, storagePressure: storagePressure) { _ in true }
  }

  /// Approximate bytes of cached full content: UTF-8 length of `contentHTML` + `imageURL`
  /// across all items. Reference fields (title, summary, …) are not counted. For Settings UI.
  public static func approximateCacheBytes(in context: ModelContext) throws -> Int {
    try context.fetch(FetchDescriptor<Item>()).reduce(0) { total, item in
      total + (item.contentHTML?.utf8.count ?? 0) + (item.imageURL?.utf8.count ?? 0)
    }
  }

  /// IDs of items whose state is starred or saved for later.
  public static func exemptItemIDs(in context: ModelContext) throws -> Set<String> {
    let states = try context.fetch(
      FetchDescriptor<ItemState>(predicate: #Predicate { $0.isStarred || $0.isSavedForLater })
    )
    return Set(states.map(\.itemID))
  }

  private static func demote(
    in context: ModelContext,
    storagePressure: Bool,
    where isEligible: (Item) -> Bool
  ) throws -> ContentRetentionResult {
    let fullRaw = ContentRetentionStatus.full.rawValue
    let candidates = try context.fetch(
      FetchDescriptor<Item>(predicate: #Predicate { $0.retentionRaw == fullRaw })
    )
    let exempt: Set<String> = storagePressure ? [] : try exemptItemIDs(in: context)

    var demoted: [String] = []
    for item in candidates where !exempt.contains(item.id) && isEligible(item) {
      item.demoteToReferenceOnly()
      demoted.append(item.id)
    }
    if !demoted.isEmpty {
      try context.save()
    }
    return ContentRetentionResult(demotedItemIDs: demoted.sorted())
  }
}

extension Item {
  /// Drop heavy content and mark reference-only. Keeps id, title, link, author,
  /// published, updated, summary, and feed. Idempotent.
  public func demoteToReferenceOnly() {
    contentHTML = nil
    imageURL = nil
    retentionStatus = .referenceOnly
  }
}
