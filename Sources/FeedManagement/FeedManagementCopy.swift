import Foundation
import OPMLService

/// User-facing Feed management strings (AUR-51).
public enum FeedManagementCopy {
  private static func text(_ key: String, _ value: String, _ comment: String) -> String {
    NSLocalizedString(key, value: value, comment: comment)
  }

  // MARK: Entry points

  public static var menuTitle: String { text("feeds.menu", "Add or Organize", "Toolbar menu: add feeds, folders, OPML") }
  public static var manageTitle: String { text("feeds.manage.title", "Feeds & Folders", "Feed management screen title") }
  public static var addFeed: String { text("feeds.add", "Add Feed…", "Menu / button: add a feed by address") }
  public static var newFolder: String { text("feeds.folder.new", "New Folder…", "Menu / button: create a folder") }
  public static var importOPML: String { text("feeds.opml.import", "Import OPML…", "Menu / button: import subscriptions") }
  public static var exportOPML: String { text("feeds.opml.export", "Export OPML…", "Menu / button: share subscriptions") }
  public static var done: String { text("feeds.done", "Done", "Close a sheet") }
  public static var cancel: String { text("feeds.cancel", "Cancel", "Cancel a sheet") }
  public static var save: String { text("feeds.save", "Save", "Save an edit") }
  public static var ok: String { text("feeds.ok", "OK", "Dismiss an alert") }

  // MARK: Add feed (stories 12–16)

  public static var addFeedTitle: String { text("feeds.add.title", "Add Feed", "Add Feed sheet title") }
  public static var addFeedPlaceholder: String {
    text("feeds.add.placeholder", "Site or feed address", "Add Feed: address field placeholder")
  }
  public static var addFeedFooter: String {
    text("feeds.add.footer", "Paste a feed address, or a site’s address to find its feeds.", "Add Feed: field hint")
  }
  public static var addFeedConfirm: String { text("feeds.add.confirm", "Add", "Add Feed: subscribe button") }
  public static var addFeedWorking: String { text("feeds.add.working", "Looking for a feed…", "Add Feed: in progress") }
  public static var chooseFeedTitle: String {
    text("feeds.add.choose.title", "Choose a Feed", "Add Feed: the page lists several feeds")
  }
  public static var chooseFeedFooter: String {
    text("feeds.add.choose.footer", "This site offers more than one feed.", "Add Feed: chooser hint")
  }
  public static var followingBadge: String { text("feeds.add.following", "Following", "Add Feed: candidate already followed") }
  public static var addAnother: String { text("feeds.add.another", "Add Another", "Add Feed: start over") }

  public static func added(_ title: String) -> String {
    String(format: text("feeds.add.added", "Now following %@.", "Add Feed: success, feed name"), title)
  }

  public static func alreadyFollowing(_ title: String) -> String {
    String(format: text("feeds.add.duplicate", "You already follow %@.", "Add Feed: duplicate warning, feed name"), title)
  }

  public static func message(for failure: AddFeedFailure) -> String {
    switch failure {
    case .notAFeed:
      text("feeds.add.error.notAFeed", "No feed was found at that address.", "Add Feed: not a feed or a page linking one")
    case .invalidAddress:
      text("feeds.add.error.invalid", "That address can’t be used for a feed.", "Add Feed: unusable address")
    case .unreachable:
      text("feeds.add.error.unreachable", "Couldn’t reach that address. Check it and your connection, then try again.", "Add Feed: request failed")
    case .unreadable:
      text("feeds.add.error.unreadable", "That feed couldn’t be read.", "Add Feed: fetched but not parseable")
    }
  }

  // MARK: Feeds (story 17, 25)

  public static var feedsSection: String { text("feeds.section.feeds", "Feeds", "Feed management: feeds section") }
  public static var noFeeds: String { text("feeds.section.feeds.empty", "No feeds yet.", "Feed management: empty feeds") }
  public static var editFeedTitle: String { text("feeds.edit.title", "Edit Feed", "Edit Feed sheet title") }
  public static var feedNameLabel: String { text("feeds.edit.name", "Name", "Edit Feed: name field label") }
  public static var feedNameFooter: String {
    text("feeds.edit.name.footer", "Only on your devices. Leave empty to use the feed’s own name.", "Edit Feed: name hint")
  }
  public static var feedFoldersSection: String { text("feeds.edit.folders", "Folders", "Edit Feed: folder memberships") }
  public static var feedNoFolders: String {
    text("feeds.edit.folders.empty", "No folders yet. Create one with New Folder.", "Edit Feed: no folders")
  }

  // MARK: Folders (stories 23–26)

  public static var foldersSection: String { text("feeds.section.folders", "Folders", "Feed management: folders section") }
  public static var noFolders: String { text("feeds.section.folders.empty", "No folders yet.", "Feed management: empty folders") }
  public static var newFolderTitle: String { text("feeds.folder.new.title", "New Folder", "New Folder sheet title") }
  public static var renameFolderTitle: String { text("feeds.folder.rename.title", "Rename Folder", "Rename Folder sheet title") }
  public static var renameFolder: String { text("feeds.folder.rename", "Rename", "Folder action: rename") }
  public static var deleteFolder: String { text("feeds.folder.delete", "Delete", "Folder action: delete") }
  public static var folderNamePlaceholder: String { text("feeds.folder.name", "Folder name", "Folder name field") }
  public static var deleteFolderConfirm: String { text("feeds.folder.delete.confirm", "Delete Folder", "Confirm folder deletion") }

  public static func deleteFolderTitle(_ name: String) -> String {
    String(format: text("feeds.folder.delete.title", "Delete “%@”?", "Delete folder confirmation title"), name)
  }

  public static var deleteFolderMessage: String {
    text("feeds.folder.delete.message", "Its feeds stay in your library.", "Delete folder: feeds are kept")
  }

  public static func feedCount(_ count: Int) -> String {
    count == 1
      ? text("feeds.folder.count.one", "1 feed", "Folder row: one feed")
      : String(format: text("feeds.folder.count", "%d feeds", "Folder row: number of feeds"), count)
  }

  public static func message(for failure: FolderEditFailure) -> String {
    switch failure {
    case .emptyName:
      text("feeds.folder.error.empty", "Enter a folder name.", "Folder name: empty")
    case .nameTaken(let existing):
      String(format: text("feeds.folder.error.taken", "There’s already a folder named “%@”.", "Folder name: taken"), existing)
    }
  }

  public static var saveFailedTitle: String { text("feeds.error.save.title", "Couldn’t Save", "A library write failed: title") }
  public static var saveFailed: String {
    text("feeds.error.save", "That change couldn’t be saved. Try again.", "A library write failed")
  }

  // MARK: OPML (stories 30–34)

  public static var opmlSection: String { text("feeds.section.opml", "Import & Export", "Feed management: OPML section") }
  public static var opmlFooter: String {
    text("feeds.section.opml.footer", "OPML moves your feeds and folders between apps. Importing again never adds duplicates.", "OPML hint")
  }
  public static var importSummaryTitle: String { text("feeds.opml.summary.title", "Import Complete", "OPML import summary title") }
  public static var importSkippedSection: String { text("feeds.opml.summary.skippedSection", "Skipped", "Import summary: skipped entries section") }
  public static var importFailedSection: String { text("feeds.opml.summary.failedSection", "Failed", "Import summary: failed entries section") }
  public static var importFailedTitle: String { text("feeds.opml.failed.title", "Couldn’t Import", "OPML import failed title") }

  public static func message(forImportError error: any Error) -> String {
    switch error as? OPMLError {
    case .empty?: text("feeds.opml.error.empty", "That file is empty.", "OPML import: empty file")
    case .notOPML?: text("feeds.opml.error.notOPML", "That file isn’t an OPML subscription list.", "OPML import: not OPML")
    case nil: text("feeds.opml.error.read", "That file couldn’t be opened.", "OPML import: unreadable file")
    }
  }
}

/// The OPML import summary (story 32): counts first, then what was skipped or failed and why.
public struct OPMLImportSummaryCopy: Equatable, Sendable {
  public struct Line: Equatable, Hashable, Sendable {
    /// Stable name for UI tests (`added`, `skipped`, `failed`, `folders`); `nil` for entry lines.
    public let key: String?
    public let label: String
    public let value: String

    init(key: String? = nil, label: String, value: String) {
      self.key = key
      self.label = label
      self.value = value
    }
  }

  /// Added / skipped / failed, always shown.
  public let counts: [Line]
  /// Folder lines, when the file created any.
  public let folders: [Line]
  /// One line per skipped entry (name, reason).
  public let skipped: [Line]
  /// One line per failed entry (name or address, reason).
  public let failed: [Line]
  /// Shown when the file was damaged part-way.
  public let note: String?

  public init(_ summary: OPMLImportSummary) {
    counts = [
      Line(key: "added", label: Self.text("opml.summary.added", "Added", "Import summary: new feeds"), value: "\(summary.added)"),
      Line(key: "skipped", label: Self.text("opml.summary.skipped", "Skipped", "Import summary: skipped entries"), value: "\(summary.skipped)"),
      Line(key: "failed", label: Self.text("opml.summary.failed", "Failed", "Import summary: failed entries"), value: "\(summary.failed)"),
    ]
    var folders: [Line] = []
    if summary.foldersCreated > 0 {
      folders.append(
        Line(key: "folders", label: Self.text("opml.summary.folders", "New folders", "Import summary: folders created"), value: "\(summary.foldersCreated)"))
    }
    self.folders = folders
    skipped = summary.skippedEntries.map { entry in
      Line(label: entry.name ?? entry.normalizedURL ?? "—", value: Self.reason(entry.reason))
    }
    failed = summary.failures.map { failure in
      Line(label: failure.name ?? failure.rawURL ?? "—", value: Self.reason(failure.reason))
    }
    note = summary.recoveredFromMalformedXML
      ? Self.text("opml.summary.malformed", "The file is damaged; only the feeds before the damage were read.", "Import summary: partial file")
      : nil
  }

  private static func reason(_ reason: OPMLImportSummary.SkipReason) -> String {
    switch reason {
    case .alreadySubscribed: text("opml.skip.following", "Already following", "Import skip reason")
    case .duplicateInFile: text("opml.skip.duplicate", "Listed twice in the file", "Import skip reason")
    case .notAFeed: text("opml.skip.notAFeed", "Not a feed", "Import skip reason")
    }
  }

  private static func reason(_ reason: OPMLImportSummary.FailureReason) -> String {
    switch reason {
    case .missingURL: text("opml.fail.missing", "No feed address", "Import failure reason")
    case .invalidURL: text("opml.fail.invalid", "Invalid address", "Import failure reason")
    case .unsupportedScheme: text("opml.fail.scheme", "Not a web address", "Import failure reason")
    case .store: text("opml.fail.store", "Couldn’t be saved", "Import failure reason")
    }
  }

  private static func text(_ key: String, _ value: String, _ comment: String) -> String {
    NSLocalizedString(key, value: value, comment: comment)
  }
}
