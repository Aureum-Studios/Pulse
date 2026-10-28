import Foundation
import Observation
import OPMLService

/// Feed management actions for one presentation context (a window's toolbar menu, or the Feeds &
/// Folders screen): which sheet is up, the folder delete confirmation, the OPML file importer and
/// its summary, and the writes behind them (AUR-51). The library is read back from the store by
/// the views; this model never caches it.
@MainActor
@Observable
public final class FeedManagementModel {
  public enum Sheet: Identifiable, Equatable, Sendable {
    case addFeed
    case newFolder
    case renameFolder(ManagedFolder)
    case editFeed(ManagedFeed)
    case importSummary(OPMLImportSummaryCopy)

    public var id: String {
      switch self {
      case .addFeed: "addFeed"
      case .newFolder: "newFolder"
      case .renameFolder(let folder): "renameFolder.\(folder.id)"
      case .editFeed(let feed): "editFeed.\(feed.id)"
      case .importSummary: "importSummary"
      }
    }
  }

  /// Replaces the system file importer (UI tests): `nil` means the pick was cancelled.
  public typealias PickOPML = @MainActor () async -> Result<Data, any Error>?

  /// Bound to `.sheet(item:)`.
  public var sheet: Sheet?
  /// The Add Feed sheet's flow while it's up.
  public private(set) var addFlow: AddFeedFlow?
  /// Bound to `.fileImporter(isPresented:)`.
  public var isImportingOPML = false
  /// Bound to the delete confirmation.
  public var folderPendingDeletion: ManagedFolder?
  /// The folder name sheet's validation message.
  public private(set) var folderNameError: String?
  /// An alert: a failed import or write. `alertTitle` is optional.
  public var alertMessage: String?
  public private(set) var alertTitle: String?

  public let library: any FeedLibraryManaging
  @ObservationIgnored private let pickOPML: PickOPML?
  /// The injected pick + import, when `pickOPML` is set (tests await it).
  @ObservationIgnored public private(set) var pendingImport: Task<Void, Never>?

  public init(library: any FeedLibraryManaging, pickOPML: PickOPML? = nil) {
    self.library = library
    self.pickOPML = pickOPML
  }

  // MARK: - Presenting

  public func showAddFeed() {
    addFlow = AddFeedFlow(library: library)
    sheet = .addFeed
  }

  public func showNewFolder() {
    folderNameError = nil
    sheet = .newFolder
  }

  public func showRename(_ folder: ManagedFolder) {
    folderNameError = nil
    sheet = .renameFolder(folder)
  }

  public func showEdit(_ feed: ManagedFeed) {
    sheet = .editFeed(feed)
  }

  public func dismissSheet() {
    sheet = nil
    addFlow = nil
  }

  // MARK: - Folders

  /// Creates (``Sheet/newFolder``) or renames (``Sheet/renameFolder(_:)``) a folder. Closes the
  /// sheet on success; otherwise keeps it open with ``folderNameError``.
  public func saveFolderName(_ name: String) {
    do {
      switch sheet {
      case .newFolder: _ = try library.createFolder(named: name)
      case .renameFolder(let folder): try library.renameFolder(id: folder.id, to: name)
      default: return
      }
      dismissSheet()
    } catch let failure as FolderEditFailure {
      folderNameError = FeedManagementCopy.message(for: failure)
    } catch {
      folderNameError = FeedManagementCopy.saveFailed
    }
  }

  public func folderNameDidChange() {
    folderNameError = nil
  }

  /// Asks before deleting.
  public func requestDelete(_ folder: ManagedFolder) {
    folderPendingDeletion = folder
  }

  /// Deletes the folder awaiting confirmation; its feeds stay.
  public func confirmDelete() {
    guard let folder = folderPendingDeletion else { return }
    folderPendingDeletion = nil
    perform { try library.deleteFolder(id: folder.id) }
  }

  // MARK: - Feeds

  /// Saves the Edit Feed sheet: local name and folder memberships. Closes it unless a write failed.
  public func saveFeed(_ feed: ManagedFeed, name: String, folderIDs: Set<String>) {
    let saved = perform {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed != (feed.customTitle ?? "") { try library.renameFeed(id: feed.id, to: trimmed) }
      if folderIDs != feed.folderIDs { try library.setFolders(folderIDs, forFeed: feed.id) }
    }
    if saved { dismissSheet() }
  }

  // MARK: - OPML

  /// Opens the file importer (or the injected pick).
  public func startImport() {
    guard pendingImport == nil else { return }
    if let pickOPML {
      pendingImport = Task { [weak self] in
        if let result = await pickOPML() { await self?.importOPML(result) }
        self?.pendingImport = nil
      }
    } else {
      isImportingOPML = true
    }
  }

  /// Imports the picked file and shows its summary, or why it couldn't be imported.
  public func importOPML(_ file: Result<Data, any Error>) async {
    do {
      let summary = try await library.importOPML(file.get())
      sheet = .importSummary(OPMLImportSummaryCopy(summary))
    } catch {
      alertTitle = FeedManagementCopy.importFailedTitle
      alertMessage = FeedManagementCopy.message(forImportError: error)
    }
  }

  /// The export the share sheet sends (built when shared, so it's current).
  public var exportFile: OPMLExportFile {
    let library = library
    return OPMLExportFile(filename: OPMLService.suggestedExportFilename()) { try await library.exportOPML() }
  }

  public func dismissAlert() {
    alertMessage = nil
    alertTitle = nil
  }

  // MARK: - Helpers

  @discardableResult
  private func perform(_ write: () throws -> Void) -> Bool {
    do {
      try write()
      return true
    } catch {
      alertTitle = nil
      alertMessage = FeedManagementCopy.saveFailed
      return false
    }
  }
}

/// The OPML export as a file for the share sheet (story 34). `contents` runs when the file is
/// shared, so it reflects the library at that moment.
public struct OPMLExportFile: Sendable {
  public let filename: String
  public let contents: @Sendable () async throws -> Data

  public init(filename: String, contents: @escaping @Sendable () async throws -> Data) {
    self.filename = filename
    self.contents = contents
  }

  /// Writes the export into a fresh temporary directory and returns the file's URL.
  public func write(to directory: URL = FileManager.default.temporaryDirectory) async throws -> URL {
    let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(filename)
    try await contents().write(to: url, options: .atomic)
    return url
  }
}
