import Foundation
import ReaderPresentation
import SwiftData
import SyncStore

/// ``ReaderLibrary`` over SyncStore's SwiftData models (AUR-50): the reader's article snapshot,
/// Star / Save for Later and `Settings.textSize`. Each write saves at once. Read state is not
/// here; it goes through ``ReaderReadStateWriting`` (LibraryMutations, AUR-55).
@MainActor
public final class SyncStoreReaderLibrary: ReaderLibrary {
  private let context: ModelContext
  private let didChangeLibrary: @MainActor () -> Void

  /// - Parameter didChangeLibrary: Called after each saved write (the app nudges sync).
  public init(context: ModelContext, didChangeLibrary: @escaping @MainActor () -> Void = {}) {
    self.context = context
    self.didChangeLibrary = didChangeLibrary
  }

  public func article(id: String) throws -> ReaderArticle? {
    guard let item = try SavedQueries.item(id, in: context) else { return nil }
    let state = try SavedQueries.state(id, in: context)
    let settings = try SyncStoreSchema.existingSettings(in: context)
    return ReaderArticle(
      title: item.title, author: item.author, sourceName: item.feed?.customTitle ?? item.feed?.title,
      published: item.published, link: item.link.flatMap(URL.init(string:)), contentHTML: item.contentHTML,
      summary: item.summary, isRead: ReadState.isRead(item, state: state, settings: settings),
      isStarred: state?.isStarred ?? false, isSavedForLater: state?.isSavedForLater ?? false)
  }

  public func storedTextSize() throws -> Double {
    try SyncStoreSchema.existingSettings(in: context)?.textSize ?? Settings.defaultTextSize
  }

  public func setTextSize(_ size: Double) throws {
    try SyncStoreSchema.settings(in: context).textSize = size
    try save()
  }

  public func setStarred(_ starred: Bool, itemID: String, at date: Date) throws {
    try SavedQueries.stateForWriting(itemID, in: context).markStarred(starred, at: date)
    try save()
  }

  public func setSavedForLater(_ saved: Bool, itemID: String, at date: Date) throws {
    try SavedQueries.stateForWriting(itemID, in: context).markSavedForLater(saved, at: date)
    try save()
  }

  /// A failed save leaves no half-applied change behind for a later save to pick up.
  private func save() throws {
    try SavedQueries.save(context)
    didChangeLibrary()
  }
}

/// TODO(AUR-55): delete once `LibraryMutations` is on main and the app passes it instead
/// (`extension LibraryMutations: ReaderReadStateWriting {}` — its `setRead(_:itemID:at:)` already
/// matches). Until then this is the reader's only read/unread write: the same model change
/// (`ItemState.markRead`) and save, minus the widget notification LibraryMutations adds.
@MainActor
public final class InterimReadStateWriter: ReaderReadStateWriting {
  private let context: ModelContext
  private let didChangeLibrary: @MainActor () -> Void

  public init(context: ModelContext, didChangeLibrary: @escaping @MainActor () -> Void = {}) {
    self.context = context
    self.didChangeLibrary = didChangeLibrary
  }

  public func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    try SavedQueries.stateForWriting(itemID, in: context).markRead(read, at: date)
    try SavedQueries.save(context)
    didChangeLibrary()
  }
}
