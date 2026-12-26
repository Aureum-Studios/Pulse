import Foundation
import ReaderPresentation
import SwiftData
import SyncStore

/// ``ReaderLibrary`` over SyncStore's SwiftData models (AUR-50): the reader's article snapshot,
/// Star / Save for Later and `Settings.textSize`. Each write saves at once. Read state is not
/// here; it goes through ``LibraryMutationsReadState`` (LibraryMutations, AUR-55).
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
      published: item.published,
      link: item.link.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) },
      contentHTML: item.contentHTML,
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

/// The reader's read / unread write (``ReaderReadStateWriting``): `LibraryMutations.setRead`
/// (AUR-55, the app's one read-state path: saves, then tells the Today widget), then the same
/// sync nudge as the reader's other writes. Nothing else here touches read state.
@MainActor
public final class LibraryMutationsReadState: ReaderReadStateWriting {
  private let mutations: LibraryMutations
  private let didChangeLibrary: @MainActor () -> Void

  /// - Parameter didChangeLibrary: Called after each saved change (the app nudges sync).
  public init(_ mutations: LibraryMutations, didChangeLibrary: @escaping @MainActor () -> Void = {}) {
    self.mutations = mutations
    self.didChangeLibrary = didChangeLibrary
  }

  public func setRead(_ read: Bool, itemID: String, at date: Date) async throws {
    try await mutations.setRead(read, itemID: itemID, at: date)
    didChangeLibrary()
  }
}
