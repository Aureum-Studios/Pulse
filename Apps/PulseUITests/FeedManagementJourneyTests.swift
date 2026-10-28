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
    static func folderActions(_ name: String) -> String { "feeds.folderRow.\(name).actions" }
    static let deleteConfirm = "feeds.folder.delete.confirm"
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

  private let timeout: TimeInterval = 15
  private var app: XCUIApplication!

  override func setUp() async throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    app = XCUIApplication()
    app.launchArguments += [
      "-PulseResetFirstRun", "-PulseInMemoryStore", "-PulseLibraryStub",
      "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
    ]
    app.launch()
    let skip = app.buttons[ID.skip]
    XCTAssertTrue(skip.waitForExistence(timeout: timeout), "onboarding not shown")
    skip.tap()
    XCTAssertTrue(element(ID.home).waitForExistence(timeout: timeout), "Today not shown after onboarding")
  }

  // MARK: - Add by URL

  func testAddFeedByURLWarnsOnDuplicateAndOffersChoicesForAHomepage() throws {
    openFollowing()
    tap(ID.menu)
    tap(ID.menuAddFeed)

    add("https://stub.pulse.test/feed.xml")
    assertResult(contains: "Now following Stub Daily")

    // The same feed again: a warning, not a second copy.
    tap(ID.addAnother)
    add("https://stub.pulse.test/feed.xml")
    assertResult(contains: "You already follow Stub Daily")

    // A homepage advertising two feeds: pick one.
    tap(ID.addAnother)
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

    tap(ID.manageImport)
    assertShows(ID.importSummary)
    assertLabel(of: ID.importCount("added"), contains: "3")
    tap(ID.importSummaryDone)
    assertShows(ID.folderRow("Imported"))
    assertShows(ID.feedRow("Stub Imported A"))

    // Importing the same file again adds nothing.
    tap(ID.manageImport)
    assertShows(ID.importSummary)
    assertLabel(of: ID.importCount("skipped"), contains: "3")
    tap(ID.importSummaryDone)

    // New folder, then rename it.
    tap(ID.manageNewFolder)
    type("Reading", into: ID.folderNameField)
    tap(ID.folderNameSave)
    assertShows(ID.folderRow("Reading"))
    folderAction("Rename", on: "Reading")
    let field = element(ID.folderNameField)
    XCTAssertTrue(field.waitForExistence(timeout: timeout))
    field.tap()
    field.clearText()
    field.typeText("Later")
    tap(ID.folderNameSave)
    assertShows(ID.folderRow("Later"))
    XCTAssertFalse(element(ID.folderRow("Reading")).exists)

    // Deleting a folder keeps its feeds.
    folderAction("Delete", on: "Imported")
    tap(ID.deleteConfirm)
    XCTAssertTrue(element(ID.folderRow("Imported")).waitForNonExistence(timeout: timeout), "folder not deleted")
    assertShows(ID.feedRow("Stub Imported A"))
    assertShows(ID.feedRow("Stub Imported B"))

    // Rename a feed.
    tap(ID.feedRow("Stub Imported A"))
    let name = element(ID.feedNameField)
    XCTAssertTrue(name.waitForExistence(timeout: timeout))
    name.tap()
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
    app.tabBars.firstMatch.buttons.element(boundBy: Tab.following.rawValue).tap()
    let following = app.buttons["shell.link.following"]
    if following.waitForExistence(timeout: timeout) { following.tap() }
    assertShows(ID.menu)
  }

  private func openManageScreen() {
    app.tabBars.firstMatch.buttons.element(boundBy: Tab.settings.rawValue).tap()
    tap(ID.manageLink)
    assertShows(ID.manageScreen)
  }

  private func add(_ address: String) {
    type(address, into: ID.addField)
    tap(ID.addConfirm)
  }

  private func folderAction(_ label: String, on folder: String) {
    tap(ID.folderActions(folder))
    let button = app.buttons[label].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: timeout), "\(label) not offered for \(folder)")
    button.tap()
  }

  private func type(_ text: String, into id: String) {
    let field = element(id)
    XCTAssertTrue(field.waitForExistence(timeout: timeout), "\(id) not shown")
    field.tap()
    field.typeText(text)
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
    let matches = NSPredicate { object, _ in
      guard let target = object as? XCUIElement, target.exists else { return false }
      return target.label.contains(text) || (target.value as? String)?.contains(text) == true
        || target.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).count > 0
    }
    let found = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: target)], timeout: timeout)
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
