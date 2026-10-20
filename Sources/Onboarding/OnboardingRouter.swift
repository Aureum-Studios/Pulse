import Foundation
import Observation
import StarterCatalog

/// What the app does for each way in (AUR-70). Production: FeedFetching `subscribe` + SyncStore,
/// `OPMLService.importOPML`, the bundled starter catalog. Tests / UI tests inject fakes.
public struct OnboardingActions {
  public var loadStarterCatalog: @MainActor () async throws -> StarterCatalog
  /// Subscribes one feed (a starter feed or a validated pasted URL).
  public var subscribe: @MainActor (URL) async throws -> Void
  /// Imports an OPML file's bytes.
  public var importOPML: @MainActor (Data) async throws -> Void
  /// Replaces the system file importer (UI tests): `nil` means the pick was cancelled.
  public var pickOPML: (@MainActor () async -> Result<Data, any Error>?)?

  public init(
    loadStarterCatalog: @escaping @MainActor () async throws -> StarterCatalog,
    subscribe: @escaping @MainActor (URL) async throws -> Void,
    importOPML: @escaping @MainActor (Data) async throws -> Void,
    pickOPML: (@MainActor () async -> Result<Data, any Error>?)? = nil
  ) {
    self.loadStarterCatalog = loadStarterCatalog
    self.subscribe = subscribe
    self.importOPML = importOPML
    self.pickOPML = pickOPML
  }
}

/// Routes `OnboardingView` choices (AUR-70):
/// - Starter → category picker over `StarterCatalogSelection` → `loadFirstFeeds` (determinate).
/// - Import OPML → file importer → `runFirstLoad { importOPML }` (indeterminate). A file that can't
///   be read is a failed load; a cancelled pick stays on welcome.
/// - Paste URL → entry sheet → `PastedFeedURL` validation → `runFirstLoad { subscribe }`. A rejected
///   address stays in the sheet with a message and is never requested.
/// - Skip → `OnboardingModel.skip()`.
/// Choices are ignored unless the model is on `welcome` with nothing else open.
@MainActor
@Observable
public final class OnboardingRouter {
  public enum Sheet: String, Identifiable, Sendable {
    case starterPicker
    case pasteURL
    public var id: String { rawValue }
  }

  public let model: OnboardingModel
  /// Bound to `.sheet(item:)`.
  public var sheet: Sheet?
  /// Bound to `.fileImporter(isPresented:)`.
  public var isImportingOPML = false
  public private(set) var starterSelection: StarterCatalogSelection?
  public private(set) var starterCatalogFailed = false
  public private(set) var pasteRejection: PastedFeedURL.Rejection?
  /// The injected OPML pick + import, when `pickOPML` is set (tests await it).
  public private(set) var pendingWork: Task<Void, Never>?

  @ObservationIgnored private let actions: OnboardingActions
  @ObservationIgnored private var isLoadingCatalog = false

  public init(model: OnboardingModel, actions: OnboardingActions) {
    self.model = model
    self.actions = actions
  }

  public func choose(_ choice: OnboardingChoice) {
    guard model.step == .welcome, sheet == nil, !isImportingOPML else { return }
    switch choice {
    case .starter:
      sheet = .starterPicker
    case .importOPML:
      if let pick = actions.pickOPML {
        pendingWork = Task { [weak self] in
          guard let result = await pick() else { return }
          await self?.importOPML(result)
        }
      } else {
        isImportingOPML = true
      }
    case .pasteURL:
      pasteRejection = nil
      sheet = .pasteURL
    case .skip:
      model.skip()
    }
  }

  public func dismissSheet() {
    sheet = nil
  }

  // MARK: Starter

  /// Loads the catalog for the picker once; after a failure, calling again retries.
  public func loadStarterCatalog() async {
    guard starterSelection == nil, !isLoadingCatalog else { return }
    isLoadingCatalog = true
    defer { isLoadingCatalog = false }
    do {
      starterSelection = StarterCatalogSelection(catalog: try await actions.loadStarterCatalog())
      starterCatalogFailed = false
    } catch {
      starterCatalogFailed = true
    }
  }

  public func toggleCategory(_ id: StarterCategory.ID) {
    starterSelection?.toggle(id)
  }

  public func setFeed(_ feed: StarterFeed, included: Bool) {
    starterSelection?.setIncluded(included, feed: feed)
  }

  public var canConfirmStarter: Bool {
    !(starterSelection?.feedsToSubscribe.isEmpty ?? true)
  }

  public func confirmStarter() async {
    guard sheet == .starterPicker, let feeds = starterSelection?.feedsToSubscribe, !feeds.isEmpty else { return }
    sheet = nil
    let subscribe = actions.subscribe
    await model.loadFirstFeeds(feeds.map(\.feedURL)) { try await subscribe($0) }
  }

  // MARK: OPML

  /// The picked file's bytes (or why it couldn't be read).
  public func importOPML(_ file: Result<Data, any Error>) async {
    isImportingOPML = false
    let importOPML = actions.importOPML
    await model.runFirstLoad {
      try await importOPML(try file.get())
    }
  }

  // MARK: Paste URL

  public func pastedTextDidChange() {
    pasteRejection = nil
  }

  public func submitPastedURL(_ raw: String) async {
    switch PastedFeedURL.parse(raw) {
    case .failure(let rejection):
      pasteRejection = rejection
    case .success(let url):
      pasteRejection = nil
      sheet = nil
      let subscribe = actions.subscribe
      await model.runFirstLoad { try await subscribe(url) }
    }
  }
}
