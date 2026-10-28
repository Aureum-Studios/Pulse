/// UI-test identifiers for Feed management (AUR-51). Never spoken, so not localized. Mirrored as
/// strings in `Apps/PulseUITests` (the UI test bundle doesn't link the package).
public enum FeedManagementAccessibilityID {
  public static let menu = "feeds.menu"
  public static let menuAddFeed = "feeds.menu.addFeed"
  public static let menuNewFolder = "feeds.menu.newFolder"
  public static let menuImport = "feeds.menu.import"
  public static let menuExport = "feeds.menu.export"
  /// Settings → Feeds & Folders.
  public static let manageLink = "feeds.manage.link"
  public static let manageScreen = "feeds.manage"
  public static let manageDone = "feeds.manage.done"
  public static let manageAddFeed = "feeds.manage.addFeed"
  public static let manageNewFolder = "feeds.manage.newFolder"
  public static let manageImport = "feeds.manage.import"
  public static let manageExport = "feeds.manage.export"

  public static let addField = "feeds.add.field"
  public static let addConfirm = "feeds.add.confirm"
  public static let addCancel = "feeds.add.cancel"
  public static let addError = "feeds.add.error"
  public static let addWorking = "feeds.add.working"
  public static let addResult = "feeds.add.result"
  public static let addDone = "feeds.add.done"
  public static let addAnother = "feeds.add.another"
  public static let chooser = "feeds.add.chooser"
  public static func choice(_ index: Int) -> String { "feeds.add.choice.\(index)" }

  public static let folderNameField = "feeds.folder.name"
  public static let folderNameSave = "feeds.folder.save"
  public static let folderNameCancel = "feeds.folder.cancel"
  public static let folderNameError = "feeds.folder.error"
  public static func folderRow(_ name: String) -> String { "feeds.folderRow.\(name)" }
  public static func folderRename(_ name: String) -> String { "feeds.folderRow.\(name).rename" }
  public static func folderDelete(_ name: String) -> String { "feeds.folderRow.\(name).delete" }
  public static let deleteConfirm = "feeds.folder.delete.confirm"

  public static func feedRow(_ name: String) -> String { "feeds.feedRow.\(name)" }
  public static let feedNameField = "feeds.edit.name"
  public static let feedSave = "feeds.edit.save"
  public static let feedCancel = "feeds.edit.cancel"
  public static func feedFolderToggle(_ name: String) -> String { "feeds.edit.folder.\(name)" }

  public static let importSummary = "feeds.opml.summary"
  public static let importSummaryDone = "feeds.opml.summary.done"
  public static func importCount(_ key: String) -> String { "feeds.opml.summary.\(key)" }
}
