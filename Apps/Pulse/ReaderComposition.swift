import Foundation
import ReaderPresentation
import SwiftData
import SyncAvailability
import SyncStore
import SyncStoreReader

/// Reader + Saved wiring (AUR-50). Wiring only: behaviour lives in `ReaderSession`
/// (ReaderPresentation) and `SyncStoreReaderLibrary` / `SavedQueries` (SyncStoreReader).
@MainActor
final class ReaderComposition {
  let library: SyncStoreReaderLibrary
  /// Read / unread. TODO(AUR-55): pass `LibraryMutations` here (it conforms as-is) and delete
  /// `InterimReadStateWriter`.
  let readState: any ReaderReadStateWriting

  init(sync: SyncComposition) {
    let controller = sync.controller
    let context = sync.modelContainer.mainContext
    // Fire-and-forget, like every other local write: the reader never waits for an iCloud round.
    let didChange: @MainActor () -> Void = { Task { await controller.localChangesDidOccur() } }
    library = SyncStoreReaderLibrary(context: context, didChangeLibrary: didChange)
    readState = InterimReadStateWriter(context: context, didChangeLibrary: didChange)
    #if DEBUG
      Self.applyLaunchArguments(ProcessInfo.processInfo.arguments, context: context)
    #endif
  }

  func session(for context: ReaderPagingContext<String>) -> ReaderSession {
    ReaderSession(context: context, library: library, readState: readState, titles: Self.titles)
  }

  static let titles = ReaderControl.Titles(
    markRead: String(localized: "Mark as Read"), markUnread: String(localized: "Mark as Unread"),
    star: String(localized: "Star"), unstar: String(localized: "Unstar"),
    save: String(localized: "Save for Later"), unsave: String(localized: "Remove from Saved for Later"))
}

#if DEBUG
  // Debug-only launch arguments (UI tests, QA). Release builds don't read them.
  extension ReaderComposition {
    /// Stores three Starred fixture items (no feed, so onboarding still runs), resetting their
    /// state every launch: unread, Starred newest first (One, Two, Three), not in Read Later.
    static let seedSavedArgument = "-PulseSeedSavedFixture"
    static let fixtureIDs = ["pulse.fixture.1", "pulse.fixture.2", "pulse.fixture.3"]

    fileprivate static func applyLaunchArguments(_ arguments: [String], context: ModelContext) {
      guard arguments.contains(seedSavedArgument) else { return }
      let names = ["One", "Two", "Three"]
      let base = Date.now
      for (index, id) in fixtureIDs.enumerated() {
        let existing = try? context.fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.id == id })).first
        if existing == nil {
          context.insert(
            Item(
              id: id, title: "Fixture \(names[index])", link: "https://example.com/pulse-fixture/\(index + 1)",
              author: "Pulse", published: base,
              contentHTML: "<p>Fixture \(names[index]) body.</p><p>Second paragraph.</p>"))
        }
        let states = (try? context.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == id }))) ?? []
        states.forEach(context.delete)
        context.insert(
          ItemState(itemID: id, isStarred: true, starredChangedAt: base.addingTimeInterval(-Double(index))))
      }
      try? context.save()
    }
  }
#endif
