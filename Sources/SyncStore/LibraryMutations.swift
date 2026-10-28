import Foundation
import SwiftData

/// Told after the library changed and the change was saved (AUR-55 PQ4 / r2 B4). The Today widget
/// bridge implements it (FeedRefreshPipeline), so read, hide, mark-all-read and remote changes
/// applied by sync reach the widget right away. Implementations must not throw back and must
/// return promptly (the bridge only schedules its update, r3 B5): a widget problem never fails,
/// rolls back or delays the change.
public protocol LibraryChangeObserving: Sendable {
  func libraryDidChange() async
}

/// Nobody listening (tests, builds without widgets).
public struct NoLibraryChangeObserver: LibraryChangeObserving {
  public init() {}
  public func libraryDidChange() async {}
}

/// Forwards to an observer connected later. The app opens the store (and builds the sync engine)
/// before it builds the widget bridge, so both get the relay and the bridge is connected once it
/// exists. A change before that is remembered (once, however many) and delivered when the
/// observer connects (r3 O7).
public final class LibraryChangeRelay: LibraryChangeObserving, @unchecked Sendable {
  private let lock = NSLock()
  private var observer: (any LibraryChangeObserving)?
  private var pending = false

  /// Whether a change arrived before any observer was connected (tests).
  var hasPendingChange: Bool { lock.withLock { pending } }

  public init() {}

  public func connect(_ observer: any LibraryChangeObserving) {
    let replay = lock.withLock {
      self.observer = observer
      defer { pending = false }
      return pending
    }
    if replay { Task { await observer.libraryDidChange() } }
  }

  public func libraryDidChange() async {
    let connected = lock.withLock {
      if self.observer == nil { pending = true }
      return self.observer
    }
    await connected?.libraryDidChange()
  }
}

public enum LibraryMutationError: Error, Equatable, Sendable {
  case feedNotFound(String)
}

/// The one place the app marks items read, hides them and marks all read (AUR-55 PQ4 / r2 B4):
/// each call changes the models, saves, and only after a successful save tells
/// `libraryChanges`. A failed save throws and tells nobody. The model methods it uses
/// (``ItemState/markRead(_:at:)``, ``Feed/advanceMarkAllRead(to:)``, ...) stay free of side
/// effects. Sync captures these edits at its next round as usual.
@MainActor
public final class LibraryMutations {
  private let context: ModelContext
  private let libraryChanges: any LibraryChangeObserving

  public init(context: ModelContext, libraryChanges: any LibraryChangeObserving) {
    self.context = context
    self.libraryChanges = libraryChanges
  }

  public func setRead(_ read: Bool, itemID: String, at date: Date = .now) async throws {
    try itemState(itemID).markRead(read, at: date)
    try await saveAndNotify()
  }

  public func setHidden(_ hidden: Bool, itemID: String, at date: Date = .now) async throws {
    try itemState(itemID).markHidden(hidden, at: date)
    try await saveAndNotify()
  }

  /// Marks everything read (the global watermark).
  public func markAllRead(at date: Date = .now) async throws {
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date)
    try await saveAndNotify()
  }

  /// Marks one feed read (its watermark). Throws ``LibraryMutationError/feedNotFound(_:)``,
  /// changing nothing, for an unknown feed.
  public func markAllRead(feedID: String, at date: Date = .now) async throws {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedID })
    descriptor.fetchLimit = 1
    guard let feed = try context.fetch(descriptor).first else { throw LibraryMutationError.feedNotFound(feedID) }
    feed.advanceMarkAllRead(to: date)
    try await saveAndNotify()
  }

  private func itemState(_ itemID: String) throws -> ItemState {
    var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    descriptor.fetchLimit = 1
    if let existing = try context.fetch(descriptor).first { return existing }
    let created = ItemState(itemID: itemID)
    context.insert(created)
    return created
  }

  private func saveAndNotify() async throws {
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    await libraryChanges.libraryDidChange()
  }
}
