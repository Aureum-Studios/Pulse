import XCTest

/// Feed management journey (AUR-51): add by URL from the feed list (plain feed, duplicate warning,
/// homepage with several feeds), then Settings → Feeds & Folders: OPML import summary, folder
/// create / rename / delete (feeds stay), feed rename, OPML export share sheet. Runs offline on an
/// in-memory library: `-PulseLibraryStub` serves canned feeds at `stub.pulse.test` and a canned
/// OPML file in place of the file picker. Every change shows without a relaunch.
@MainActor
final class FeedManagementJourneyTests: XCTestCase {
  // Mirrors `FeedManagementAccessibilityID` (the UI test bundle doesn't link the package).
  private enum ID {
    static let home = "pulse.home"
    static let skip = "onboarding.choice.skip"
    static let menu = "feeds.menu"
    static let menuAddFeed = "feeds.menu.addFeed"
    static let manageLink = "feeds.manage.link"
    static let manageScreen = "feeds.manage"
    static let manageDone = "feeds.manage.done"
    static let manageImport = "feeds.manage.import"
    static let manageExport = "feeds.manage.export"
    static let manageNewFolder = "feeds.manage.newFolder"
    static let addField = "feeds.add.field"
    static let addConfirm = "feeds.add.confirm"
    static let addResult = "feeds.add.result"
    static let addAnother = "feeds.add.another"
    static let addDone = "feeds.add.done"
    static let chooser = "feeds.add.chooser"
    static func choice(_ index: Int) -> String { "feeds.add.choice.\(index)" }
    static let folderNameField = "feeds.folder.name"
    static let folderNameSave = "feeds.folder.save"
    static func folderRow(_ name: String) -> String { "feeds.folderRow.\(name)" }
    static func folderRename(_ name: String) -> String { "feeds.folderRow.\(name).rename" }
    static func folderDelete(_ name: String) -> String { "feeds.folderRow.\(name).delete" }
    static let deleteConfirm = "feeds.folder.delete.confirm"
    /// `FeedManagementCopy.deleteFolderConfirm` (en).
    static let deleteConfirmLabel = "Delete Folder"
    static func feedRow(_ name: String) -> String { "feeds.feedRow.\(name)" }
    static let feedNameField = "feeds.edit.name"
    static let feedSave = "feeds.edit.save"
    static let importSummary = "feeds.opml.summary"
    static let importSummaryDone = "feeds.opml.summary.done"
    static func importCount(_ key: String) -> String { "feeds.opml.summary.\(key)" }
  }

  /// Tab bar order (`ShellTab.allCases`); tab buttons carry no identifiers.
  private enum Tab: Int {
    case today, following, saved, settings
  }

  /// Generous: the shared test Mac runs many simulators at once.
  private let timeout: TimeInterval = 30
  private var app: XCUIApplication!

  override func setUp() async throws {
    // Navigates by the iPhone tab bar; the screens and sheets are the same on iPad.
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone navigation")
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseInMemoryStore", "-PulseLibraryStub",
      "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    // Under load the first snapshot can fail before the app's accessibility server is up (AUR-82).
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), "app never reached the foreground")
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown")
    tap(skip, until: element(ID.home))
  }

  // MARK: - Add by URL

  func testAddFeedByURLWarnsOnDuplicateAndOffersChoicesForAHomepage() throws {
    openFollowing()
    tap(ID.menu, until: ID.menuAddFeed)
    tap(ID.menuAddFeed, until: ID.addField)

    add("https://stub.pulse.test/feed.xml")
    assertResult(contains: "Now following Stub Daily")

    // The same feed again: a warning, not a second copy.
    tap(ID.addAnother, until: ID.addField)
    add("https://stub.pulse.test/feed.xml")
    assertResult(contains: "You already follow Stub Daily")

    // A homepage advertising two feeds: pick one.
    tap(ID.addAnother, until: ID.addField)
    add("stub.pulse.test")
    assertShows(ID.chooser)
    assertShows(ID.choice(1))
    tap(ID.choice(0))
    assertResult(contains: "Now following Stub Posts")
    tap(ID.addDone)
    XCTAssertTrue(element(ID.addField).waitForNonExistence(timeout: timeout), "Add Feed sheet still shown")

    // Both are in the library at once.
    openManageScreen()
    assertShows(ID.feedRow("Stub Daily"))
    assertShows(ID.feedRow("Stub Posts"))
  }

  // MARK: - OPML, folders, rename, export

  func testImportOrganizeAndExportFromSettings() throws {
    openManageScreen()

    tap(ID.manageImport, until: ID.importSummary)
    assertLabel(of: ID.importCount("added"), contains: "3")
    tap(ID.importSummaryDone)
    assertShows(ID.folderRow("Imported"))
    assertShows(ID.feedRow("Stub Imported A"))

    // Importing the same file again adds nothing.
    tap(ID.manageImport, until: ID.importSummary)
    assertLabel(of: ID.importCount("skipped"), contains: "3")
    tap(ID.importSummaryDone)

    // New folder, then rename it.
    tap(ID.manageNewFolder, until: ID.folderNameField)
    type("Reading", into: ID.folderNameField)
    // On a loaded simulator a tap right after typing is sometimes dropped; Save closes the sheet,
    // so retrying until the row shows can't save twice.
    tap(ID.folderNameSave, until: ID.folderRow("Reading"))
    tap(ID.folderRename("Reading"), until: ID.folderNameField)
    let field = element(ID.folderNameField)
    field.tap()
    dismissKeyboardIntro()
    field.clearText()
    field.typeText("Later")
    tap(ID.folderNameSave, until: ID.folderRow("Later"))
    XCTAssertFalse(element(ID.folderRow("Reading")).exists)

    // Deleting a folder keeps its feeds.
    let confirm = deleteConfirmButton()
    tap(element(ID.folderDelete("Imported")), until: confirm)
    confirm.tap()
    XCTAssertTrue(element(ID.folderRow("Imported")).waitForNonExistence(timeout: timeout), "folder not deleted")
    assertShows(ID.feedRow("Stub Imported A"))
    assertShows(ID.feedRow("Stub Imported B"))

    // Rename a feed.
    tap(ID.feedRow("Stub Imported A"))
    let name = element(ID.feedNameField)
    XCTAssertTrue(name.waitForExistence(timeout: timeout))
    name.tap()
    dismissKeyboardIntro()
    name.typeText("My Pick")
    tap(ID.feedSave)
    assertShows(ID.feedRow("My Pick"))

    // Export opens the share sheet.
    tap(ID.manageExport)
    let shareSheet = app.otherElements["ActivityListView"]
    if !shareSheet.waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail("share sheet not shown")
    }
  }

  // MARK: - Steps

  private func openFollowing() {
    tap(app.tabBars.firstMatch.buttons.element(boundBy: Tab.following.rawValue), until: element("shell.link.following"))
    tap(element("shell.link.following"), until: element(ID.menu))
    assertShows(ID.menu)
  }

  private func openManageScreen() {
    tap(app.tabBars.firstMatch.buttons.element(boundBy: Tab.settings.rawValue), until: element(ID.manageLink))
    tap(ID.manageLink, until: ID.manageScreen)
  }

  private func add(_ address: String) {
    type(address, into: ID.addField)
    tap(ID.addConfirm)
  }

  private func type(_ text: String, into id: String) {
    let field = element(id)
    XCTAssertTrue(field.waitForExistence(timeout: timeout), "\(id) not shown")
    field.tap()
    dismissKeyboardIntro()
    field.typeText(text)
  }

  /// A fresh simulator's first keyboard shows the slide-to-type intro over the sheet, and taps on
  /// the sheet's buttons then go nowhere. Dismiss it if it shows.
  private func dismissKeyboardIntro() {
    let intro = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch
    guard intro.waitForExistence(timeout: 2) else { return }
    let button = app.buttons["Continue"].firstMatch
    if button.exists { button.tap() }
  }

  /// Taps until `next` shows: under load a tap can be dropped (see AUR-82).
  private func tap(_ id: String, until next: String, file: StaticString = #filePath, line: UInt = #line) {
    tap(element(id), until: element(next), file: file, line: line)
  }

  private func tap(_ target: XCUIElement, until next: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    let deadline = Date().addingTimeInterval(timeout * 2)
    while Date() < deadline {
      if next.exists { return }
      if target.waitForExistence(timeout: 5), target.isHittable { target.tap() }
      if next.waitForExistence(timeout: 10) { return }
    }
    attachHierarchy()
    XCTFail("\(next) not shown after tapping \(target)", file: file, line: line)
  }

  private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    let target = element(id)
    if !target.waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail("\(id) not shown", file: file, line: line)
      return
    }
    target.tap()
  }

  private func assertResult(contains text: String, file: StaticString = #filePath, line: UInt = #line) {
    assertLabel(of: ID.addResult, contains: text, file: file, line: line)
  }

  private func assertLabel(of id: String, contains text: String, file: StaticString = #filePath, line: UInt = #line) {
    let target = element(id)
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND (label CONTAINS %@ OR value CONTAINS %@)", text, text), object: target)
    let found = XCTWaiter().wait(for: [expectation], timeout: timeout)
    if found != .completed {
      attachHierarchy()
      XCTFail("\(id) doesn't show “\(text)”", file: file, line: line)
    }
  }

  private func assertShows(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    if !element(id).waitForExistence(timeout: timeout) {
      attachHierarchy()
      XCTFail("\(id) not shown", file: file, line: line)
    }
  }

  /// The delete confirmation's destructive button. Matched by label too: a confirmation dialog's
  /// buttons don't always carry their SwiftUI identifier into the accessibility tree.
  private func deleteConfirmButton() -> XCUIElement {
    app.buttons.matching(
      NSPredicate(format: "identifier == %@ OR label == %@", ID.deleteConfirm, ID.deleteConfirmLabel)
    ).firstMatch
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func attachHierarchy() {
    let attachment = XCTAttachment(string: app.debugDescription)
    attachment.name = "hierarchy"
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}

extension XCUIElement {
  fileprivate func clearText() {
    guard let current = value as? String, !current.isEmpty else { return }
    typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
  }
}
