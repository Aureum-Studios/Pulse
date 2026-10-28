import Foundation
import SettingsPresentation
import SwiftData
import SyncStore

/// Settings → Storage over SyncStore's retention: size is `approximateCacheBytes`, clear is the
/// user-initiated `clearCache` (starred / saved keep content; feeds, items and state stay).
@MainActor
public final class SwiftDataCachedContent: CachedContentStoring {
  private let context: ModelContext

  public init(context: ModelContext) {
    self.context = context
  }

  public func cachedContentBytes() async throws -> Int {
    try ContentRetention.approximateCacheBytes(in: context)
  }

  public func clearCachedContent() async throws {
    do {
      try ContentRetention.clearCache(in: context)
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }
}

/// Writes the synced reading settings. Text size goes through the same grid and range as the
/// reader's control, so Settings and the reader never disagree.
@MainActor
public final class ReadingSettingsEditor {
  private let context: ModelContext

  public init(context: ModelContext) {
    self.context = context
  }

  public func setTextSize(_ value: Double) throws {
    do {
      try SyncStoreSchema.settings(in: context).textSize = TextSizeSetting.normalizedForDisplay(value)
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }
}
