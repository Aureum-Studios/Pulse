import Foundation
import Testing
@testable import Onboarding
import StarterCatalog

private struct Boom: Error {}

private func url(_ string: String) -> URL { URL(string: string)! }

private let catalog = StarterCatalog(categories: [
  StarterCategory(id: "tech", name: LocalizedText(["en": "Tech"]), feeds: [
    StarterFeed(feedURL: url("https://a.com/feed"), title: "A"),
    StarterFeed(feedURL: url("https://b.com/feed"), title: "B"),
  ]),
  StarterCategory(id: "science", name: LocalizedText(["en": "Science"]), feeds: [
    StarterFeed(feedURL: url("https://c.com/feed"), title: "C"),
  ]),
])

/// Records what the router asked the app to do.
@MainActor
private final class Recorder {
  var subscribed: [URL] = []
  var imported: [Data] = []
  var failSubscribe = false
  var failImport = false
  var catalogLoads = 0
  var catalogFails = false

  func actions(pickOPML: (@MainActor () async -> Result<Data, any Error>?)? = nil) -> OnboardingActions {
    OnboardingActions(
      loadStarterCatalog: { [self] in
        catalogLoads += 1
        if catalogFails { throw Boom() }
        return catalog
      },
      subscribe: { [self] in
        if failSubscribe { throw Boom() }
        subscribed.append($0)
      },
      importOPML: { [self] in
        if failImport { throw Boom() }
        imported.append($0)
      },
      pickOPML: pickOPML
    )
  }
}

// MARK: - AUR-70: route each way in

@MainActor
struct OnboardingRouterTests {
  @Test func starterOpensThePicker() {
    let router = OnboardingRouter(model: OnboardingModel(), actions: Recorder().actions())
    router.choose(.starter)
    #expect(router.sheet == .starterPicker)
  }

  @Test func pickerLoadsTheCatalogOnce() async {
    let recorder = Recorder()
    let router = OnboardingRouter(model: OnboardingModel(), actions: recorder.actions())
    await router.loadStarterCatalog()
    await router.loadStarterCatalog()
    #expect(recorder.catalogLoads == 1)
    #expect(router.starterSelection?.catalog == catalog)
  }

  @Test func catalogFailureIsReportedAndRetryable() async {
    let recorder = Recorder()
    recorder.catalogFails = true
    let router = OnboardingRouter(model: OnboardingModel(), actions: recorder.actions())
    await router.loadStarterCatalog()
    #expect(router.starterCatalogFailed)
    #expect(router.starterSelection == nil)
    recorder.catalogFails = false
    await router.loadStarterCatalog()
    #expect(!router.starterCatalogFailed)
    #expect(router.starterSelection != nil)
  }

  @Test func confirmingStarterSubscribesTheSelectionWithDeterminateProgress() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.starter)
    await router.loadStarterCatalog()
    router.toggleCategory("tech")
    router.toggleCategory("science")
    router.setFeed(StarterFeed(feedURL: url("https://b.com/feed"), title: "B"), included: false)
    await router.confirmStarter()
    #expect(router.sheet == nil)
    #expect(recorder.subscribed == [url("https://a.com/feed"), url("https://c.com/feed")])
    #expect(model.step == .finished)
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 2, succeeded: 2, total: 2))
  }

  @Test func confirmingAnEmptyStarterSelectionDoesNothing() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.starter)
    await router.loadStarterCatalog()
    #expect(!router.canConfirmStarter)
    await router.confirmStarter()
    #expect(router.sheet == .starterPicker)
    #expect(model.step == .welcome)
  }

  @Test func cancellingASheetStaysOnWelcome() {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions())
    router.choose(.pasteURL)
    #expect(router.sheet == .pasteURL)
    router.dismissSheet()
    #expect(router.sheet == nil)
    #expect(model.step == .welcome)
  }

  @Test func importOPMLOpensTheFileImporter() {
    let router = OnboardingRouter(model: OnboardingModel(), actions: Recorder().actions())
    router.choose(.importOPML)
    #expect(router.isImportingOPML)
  }

  @Test func pickedOPMLIsImportedWithIndeterminateProgress() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.importOPML)
    await router.importOPML(.success(Data("<opml/>".utf8)))
    #expect(!router.isImportingOPML)
    #expect(recorder.imported == [Data("<opml/>".utf8)])
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 1, succeeded: 1, total: nil))
    #expect(model.step == .finished)
  }

  @Test func unreadableOPMLFileIsAFailedLoad() async {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions())
    router.choose(.importOPML)
    await router.importOPML(.failure(Boom()))
    #expect(model.step == .allFailed(FirstFeedsProgress(attempted: 1, succeeded: 0, total: nil)))
  }

  @Test func failedImportShowsAllFailed() async {
    let recorder = Recorder()
    recorder.failImport = true
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    await router.importOPML(.success(Data()))
    #expect(model.step == .allFailed(FirstFeedsProgress(attempted: 1, succeeded: 0, total: nil)))
  }

  @Test func pickOPMLOverrideSkipsTheSystemImporter() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(
      model: model, actions: recorder.actions(pickOPML: { .success(Data("fixture".utf8)) }))
    router.choose(.importOPML)
    #expect(!router.isImportingOPML)
    await router.pendingWork?.value
    #expect(recorder.imported == [Data("fixture".utf8)])
    #expect(model.step == .finished)
  }

  @Test func pickOPMLOverrideReturningNilIsACancel() async {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions(pickOPML: { nil }))
    router.choose(.importOPML)
    await router.pendingWork?.value
    #expect(model.step == .welcome)
  }

  @Test func pasteURLOpensTheEntrySheet() {
    let router = OnboardingRouter(model: OnboardingModel(), actions: Recorder().actions())
    router.choose(.pasteURL)
    #expect(router.sheet == .pasteURL)
  }

  @Test func validPastedURLIsSubscribedWithIndeterminateProgress() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.pasteURL)
    await router.submitPastedURL("  example.com/feed.xml ")
    #expect(router.sheet == nil)
    #expect(router.pasteRejection == nil)
    #expect(recorder.subscribed == [url("https://example.com/feed.xml")])
    #expect(model.step == .finished)
  }

  @Test func rejectedPastedURLNeverReachesSubscribe() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.pasteURL)
    await router.submitPastedURL("file:///etc/passwd")
    #expect(router.pasteRejection == .unsupportedScheme("file"))
    #expect(router.sheet == .pasteURL)
    #expect(recorder.subscribed.isEmpty)
    #expect(model.step == .welcome)
  }

  @Test func editingClearsThePasteRejection() async {
    let router = OnboardingRouter(model: OnboardingModel(), actions: Recorder().actions())
    router.choose(.pasteURL)
    await router.submitPastedURL("")
    #expect(router.pasteRejection == .empty)
    router.pastedTextDidChange()
    #expect(router.pasteRejection == nil)
  }

  @Test func failedPastedURLShowsAllFailedThenRetryReturnsToWelcome() async {
    let recorder = Recorder()
    recorder.failSubscribe = true
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    router.choose(.pasteURL)
    await router.submitPastedURL("https://example.com/feed")
    #expect(model.step == .allFailed(FirstFeedsProgress(attempted: 1, succeeded: 0, total: nil)))
    model.retry()
    #expect(model.step == .welcome)
  }

  @Test func skipFinishes() {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions())
    router.choose(.skip)
    #expect(model.step == .finished)
  }

  // r1: pin the guards mutation testing found unpinned.

  @Test func choicesAreIgnoredWhileASheetIsOpen() {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions())
    router.choose(.starter)
    router.choose(.pasteURL)
    router.choose(.importOPML)
    router.choose(.skip)
    #expect(router.sheet == .starterPicker)
    #expect(!router.isImportingOPML)
    #expect(model.step == .welcome)
  }

  @Test func choicesAreIgnoredWhileTheImporterIsOpen() {
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: Recorder().actions())
    router.choose(.importOPML)
    router.choose(.starter)
    router.choose(.pasteURL)
    router.choose(.skip)
    #expect(router.sheet == nil)
    #expect(router.isImportingOPML)
    #expect(model.step == .welcome)
  }

  @Test func reopeningPasteURLClearsTheOldRejection() async {
    let router = OnboardingRouter(model: OnboardingModel(), actions: Recorder().actions())
    router.choose(.pasteURL)
    await router.submitPastedURL("file:///etc/passwd")
    #expect(router.pasteRejection != nil)
    router.dismissSheet()
    router.choose(.pasteURL)
    #expect(router.pasteRejection == nil)
  }

  @Test func confirmStarterNeedsThePickerOpen() async {
    let recorder = Recorder()
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    await router.loadStarterCatalog()
    router.toggleCategory("tech")
    #expect(router.canConfirmStarter)
    await router.confirmStarter()
    #expect(recorder.subscribed.isEmpty)
    #expect(model.step == .welcome)
  }

  @Test func choicesAreIgnoredOffWelcome() async {
    let recorder = Recorder()
    recorder.failSubscribe = true
    let model = OnboardingModel()
    let router = OnboardingRouter(model: model, actions: recorder.actions())
    await router.submitPastedURL("https://example.com/feed")
    #expect(model.step != .welcome)
    router.choose(.starter)
    router.choose(.importOPML)
    #expect(router.sheet == nil)
    #expect(!router.isImportingOPML)
  }
}

struct OnboardingRoutingCopyTests {
  @Test func copyIsExact() {
    #expect(OnboardingCopy.cancelTitle == "Cancel")
    #expect(OnboardingCopy.starterTitle == "Starter topics")
    #expect(OnboardingCopy.starterConfirmTitle == "Add feeds")
    #expect(OnboardingCopy.starterLoadFailed == "Couldn’t load starter topics.")
    #expect(OnboardingCopy.pasteURLPlaceholder == "Site or feed address")
    #expect(OnboardingCopy.pasteURLAddTitle == "Add")
    #expect(OnboardingCopy.decidingLabel == "Checking for your feeds")
  }
}
