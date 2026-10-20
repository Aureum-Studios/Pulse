import Foundation
import Testing
@testable import Onboarding

@MainActor
private final class FakeCompletionStore: FirstRunCompletionStoring {
  var isCompleted: Bool
  private(set) var markCount = 0
  init(completed: Bool = false) { isCompleted = completed }
  func markCompleted() {
    isCompleted = true
    markCount += 1
  }
}

// MARK: - AUR-70: present on first launch when the gate allows; dismiss after "You're all set"

@MainActor
struct FirstRunPresentationTests {
  @Test func firstLaunchDecidesBeforeShowingAnything() {
    let presentation = FirstRunPresentation(store: FakeCompletionStore())
    #expect(presentation.phase == .deciding)
  }

  @Test func completedFirstRunIsDismissedWithoutAskingTheGate() async {
    let presentation = FirstRunPresentation(store: FakeCompletionStore(completed: true))
    #expect(presentation.phase == .dismissed)
    var asked = false
    await presentation.resolve { asked = true; return true }
    #expect(!asked)
    #expect(presentation.phase == .dismissed)
  }

  @Test func gateShowShowsOnboarding() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    await presentation.resolve { true }
    #expect(presentation.phase == .onboarding)
    #expect(!store.isCompleted)
  }

  @Test func gateSkipDismissesAndRemembersFirstRunIsDone() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    await presentation.resolve { false }
    #expect(presentation.phase == .dismissed)
    #expect(store.isCompleted)
  }

  @Test func resolvesOnceEvenIfAskedAgain() async {
    let presentation = FirstRunPresentation(store: FakeCompletionStore())
    var asks = 0
    await presentation.resolve { asks += 1; return true }
    await presentation.resolve { asks += 1; return false }
    #expect(asks == 1)
    #expect(presentation.phase == .onboarding)
  }

  @Test func finishingAloneDoesNotDismiss() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    await presentation.resolve { true }
    presentation.model.skip()
    #expect(presentation.model.step == .finished)
    // The view is still mounted: "You're all set" hasn't been posted yet.
    #expect(presentation.phase == .onboarding)
    #expect(!store.isCompleted)
  }

  @Test func dismissesOnlyAfterTheFinishedAnnouncementPosted() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    await presentation.resolve { true }
    presentation.didAnnounce(.welcome)
    #expect(presentation.phase == .onboarding)
    presentation.model.skip()
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .dismissed)
    #expect(store.isCompleted)
    #expect(store.markCount == 1)
  }

  @Test func staleFinishedAnnouncementDoesNotDismiss() async {
    // An announcement callback for `.finished` that doesn't match the model is ignored.
    let presentation = FirstRunPresentation(store: FakeCompletionStore())
    await presentation.resolve { true }
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .onboarding)
  }

  @Test func announcementsWhileDecidingAreIgnored() {
    let presentation = FirstRunPresentation(store: FakeCompletionStore())
    presentation.model.skip()
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .deciding)
  }
}

// MARK: - Completion store

@MainActor
struct UserDefaultsFirstRunCompletionStoreTests {
  @Test func persistsCompletion() throws {
    let suite = "aur70.firstRun.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = UserDefaultsFirstRunCompletionStore(defaults: defaults)
    #expect(!store.isCompleted)
    store.markCompleted()
    #expect(UserDefaultsFirstRunCompletionStore(defaults: defaults).isCompleted)
  }

  @Test func resetClearsCompletion() throws {
    let suite = "aur70.firstRun.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = UserDefaultsFirstRunCompletionStore(defaults: defaults)
    store.markCompleted()
    store.reset()
    #expect(!store.isCompleted)
  }

  @Test func keyIsStable() {
    #expect(UserDefaultsFirstRunCompletionStore.key == "onboarding.firstRunCompleted")
  }
}
