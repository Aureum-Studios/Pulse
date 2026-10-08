import Foundation
import SwiftData

/// Outcome of a retention pass or cache clear.
public struct ContentRetentionResult: Equatable, Sendable {
  /// IDs of items demoted to `.referenceOnly`, sorted ascending.
  public var demotedItemIDs: [String]

  public init(demotedItemIDs: [String] = []) {
    self.demotedItemIDs = demotedItemIDs
  }
}

/// Local content retention: 30-day full-content window, starred/saved exemption,
/// storage-pressure override, user-initiated cache clear, and cache size metric.
///
/// Invariants: never deletes `Item`, `ItemState`, `Feed`, or `Folder` rows. Demotion only
/// clears heavy fields (`contentHTML`, `imageURL`), bounds `summary` to
/// ``referenceSummaryMaxLength`` characters, and keeps identity, title, link, author, dates,
/// and feed. Candidates are selected by content presence (see ``Item/needsDemotion``), not by
/// `retentionRaw == "full"`, so rows with a stale/unknown status but leftover content are
/// still reclaimed; already-demoted rows are skipped, so passes are idempotent.
///
/// Not actor-isolated: callers use it on whichever actor owns the `ModelContext`.
public enum ContentRetention {
  /// Full content is kept for 30 days (age strictly greater than this is expired).
  public static let fullContentWindow: TimeInterval = 30 * 24 * 3600

  /// Max `summary` length (in `Character`s) kept on a reference-only item: a short excerpt
  /// for list rows / search, roughly two to three sentences. Longer summaries are truncated
  /// on demotion (plain prefix; no HTML sanitizing).
  public static let referenceSummaryMaxLength = 500

  /// Retention pass — run on launch and after refresh.
  ///
  /// Demotes items older than ``fullContentWindow`` relative to `now`. Age basis is
  /// `published ?? updatedAt` (`published` always wins when set); items with neither date
  /// are treated as not expired. Selection is by content presence, so an expired row is
  /// demoted even if its `retentionRaw` is `.referenceOnly` (content regained) or unknown.
  /// Starred / saved-for-later items are exempt unless `storagePressure` is true.
  /// - Parameter now: injected clock value (tests pass a fixed date).
  @discardableResult
  public static func run(
    in context: ModelContext,
    now: Date = .now,
    storagePressure: Bool = false
  ) throws -> ContentRetentionResult {
    try demote(in: context, storagePressure: storagePressure) { item in
      isExpired(published: item.published, updatedAt: item.updatedAt, now: now)
    }
  }

  /// User-initiated "Clear cache": demotes every item that still has heavy content (or an
  /// oversized summary / non-reference status), regardless of age or `retentionRaw`.
  /// Starred / saved items keep content unless `storagePressure` is true (same exemption rule
  /// as ``run(in:now:storagePressure:)``). Subscriptions and `ItemState` are never touched.
  /// Afterwards ``approximateCacheBytes(in:)`` equals the exempt items' reclaimable bytes.
  @discardableResult
  public static func clearCache(
    in context: ModelContext,
    storagePressure: Bool = false
  ) throws -> ContentRetentionResult {
    try demote(in: context, storagePressure: storagePressure) { _ in true }
  }

  /// Approximate reclaimable cache bytes, for the Settings UI: per item, UTF-8 length of
  /// `contentHTML` + `imageURL` plus the summary overflow (UTF-8 bytes beyond the summary's
  /// ``referenceSummaryMaxLength``-character truncated form). Other reference fields are not
  /// counted.
  public static func approximateCacheBytes(in context: ModelContext) throws -> Int {
    try context.fetch(FetchDescriptor<Item>()).reduce(0) { $0 + $1.reclaimableBytes }
  }

  /// Pure age check: expired iff `published ?? updatedAt` is strictly older than
  /// ``fullContentWindow`` before `now`. Undated → not expired.
  static func isExpired(published: Date?, updatedAt: Date?, now: Date) -> Bool {
    guard let date = published ?? updatedAt else { return false }
    return date < now.addingTimeInterval(-fullContentWindow)
  }

  /// IDs of items whose state is starred or saved for later.
  static func exemptItemIDs(in context: ModelContext) throws -> Set<String> {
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
    // Fetch all and filter in memory: summary-length overflow isn't expressible in #Predicate.
    let candidates = try context.fetch(FetchDescriptor<Item>()).filter(\.needsDemotion)
    let exempt: Set<String> = storagePressure ? [] : try exemptItemIDs(in: context)

    var demoted: [String] = []
    for item in candidates where !exempt.contains(item.id) && isEligible(item) {
      item.demoteToReferenceOnly()
      demoted.append(item.id)
    }
    if !demoted.isEmpty {
      do {
        try context.save()
      } catch {
        context.rollback()
        throw error
      }
    }
    return ContentRetentionResult(demotedItemIDs: demoted.sorted())
  }
}
