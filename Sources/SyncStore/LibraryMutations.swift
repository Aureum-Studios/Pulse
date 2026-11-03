import Foundation
import SwiftData
import SyncAvailability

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

/// Told after a local library change was saved, so sync captures it and pushes it promptly
/// (AUR-84). ``LibraryMutations`` calls it once per saved change, right after
/// ``LibraryChangeObserving/libraryDidChange()``. Synchronous on purpose: an implementation only
/// schedules the sync and returns, so a mark never waits for iCloud (SPEC § Sync, local-first).
@MainActor
public protocol LocalChangesSyncing {
  func localChangesDidOccur()
}

/// No sync (tests, previews).
public struct NoLocalChangesSync: LocalChangesSyncing {
  public init() {}
  public func localChangesDidOccur() {}
}

/// The app's ``LocalChangesSyncing``: hands each saved change to the sync controller's
/// ``SyncAvailabilityController/localChangesDidOccur()`` (capture now, push when sync can run)
/// without waiting for it, like every other local write (`FirstRunLibrary.didChangeLibrary`).
public struct SyncControllerLocalChanges: LocalChangesSyncing {
  private let controller: SyncAvailabilityController

  public init(_ controller: SyncAvailabilityController) { self.controller = controller }

  public func localChangesDidOccur() {
    let controller = controller
    Task { await controller.localChangesDidOccur() }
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
  private let localChanges: any LocalChangesSyncing

  public init(
    context: ModelContext, libraryChanges: any LibraryChangeObserving, localChanges: any LocalChangesSyncing
  ) {
    self.context = context
    self.libraryChanges = libraryChanges
    self.localChanges = localChanges
  }

  /// No-op (nothing saved, told or pushed) when the item already has that read state.
  public func setRead(_ read: Bool, itemID: String, at date: Date = .now) async throws {
    let existing = try existingItemState(itemID)
    guard (existing?.isRead ?? false) != read else { return }
    (existing ?? insertItemState(itemID)).markRead(read, at: date)
    try await saveAndNotify()
  }

  /// No-op (nothing saved, told or pushed) when the item already has that hidden state.
  public func setHidden(_ hidden: Bool, itemID: String, at date: Date = .now) async throws {
    let existing = try existingItemState(itemID)
    guard (existing?.isHidden ?? false) != hidden else { return }
    (existing ?? insertItemState(itemID)).markHidden(hidden, at: date)
    try await saveAndNotify()
  }

  /// Marks everything read (the global watermark). No-op when the watermark is already at or
  /// past `date` (it only moves forward).
  public func markAllRead(at date: Date = .now) async throws {
    let current = try SyncStoreSchema.settings(in: context).globalMarkAllReadBefore
    guard ReadState.advanced(current, to: date) != current else { return }
    try SyncStoreSchema.advanceGlobalMarkAllRead(in: context, to: date)
    try await saveAndNotify()
  }

  /// Marks one feed read (its watermark). Throws ``LibraryMutationError/feedNotFound(_:)``,
  /// changing nothing, for an unknown feed; no-op when the feed's watermark is already at or past
  /// `date`.
  public func markAllRead(feedID: String, at date: Date = .now) async throws {
    var descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.normalizedURL == feedID })
    descriptor.fetchLimit = 1
    guard let feed = try context.fetch(descriptor).first else { throw LibraryMutationError.feedNotFound(feedID) }
    guard ReadState.advanced(feed.markAllReadBefore, to: date) != feed.markAllReadBefore else { return }
    feed.advanceMarkAllRead(to: date)
    try await saveAndNotify()
  }

  private func existingItemState(_ itemID: String) throws -> ItemState? {
    var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
  }

  private func insertItemState(_ itemID: String) -> ItemState {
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
    // Widget first, then sync (AUR-84): both only schedule their work, so neither delays the
    // other, and the snapshot never waits behind an iCloud round.
    await libraryChanges.libraryDidChange()
    localChanges.localChangesDidOccur()
  }
}
