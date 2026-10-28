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

/// Parks the gate until the test opens it.
@MainActor
private final class Latch {
  private var continuation: CheckedContinuation<Bool, Never>?
  private(set) var waiters = 0

  func wait() async -> Bool {
    waiters += 1
    return await withCheckedContinuation { continuation = $0 }
  }

  func open(returning value: Bool) {
    continuation?.resume(returning: value)
    continuation = nil
  }

  func untilWaiting(sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<10_000 where continuation == nil { await Task.yield() }
    if continuation == nil { Issue.record("nothing reached the gate", sourceLocation: sourceLocation) }
  }
}

/// A gate that answers only when the test opens it, and tells the test once its answer has been
/// handed back to `resolve`'s gate task. Ordering, not timing: the gate task runs on the main
/// actor and yields the answer in the same job the closure returns in, so a main-actor task
/// enqueued before returning runs after the answer was delivered.
@MainActor
private final class ParkedGate {
  private var parked: CheckedContinuation<Bool, Never>?
  private var pending: Bool?
  private var delivered = false
  private var deliveryWaiter: CheckedContinuation<Void, Never>?

  func answer() async -> Bool {
    let value: Bool
    if let pending {
      value = pending
    } else {
      value = await withCheckedContinuation { parked = $0 }
    }
    Task { @MainActor in
      self.delivered = true
      self.deliveryWaiter?.resume()
      self.deliveryWaiter = nil
    }
    return value
  }

  func open(returning value: Bool) {
    if let parked {
      self.parked = nil
      parked.resume(returning: value)
    } else {
      pending = value
    }
  }

  func untilAnswerDelivered() async {
    guard !delivered else { return }
    await withCheckedContinuation { deliveryWaiter = $0 }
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

  // MARK: r1 B2: the decision is capped; a slow sync round shows onboarding

  @Test func decisionTimeoutIsTenSeconds() {
    #expect(FirstRunPresentation.decisionTimeout == .seconds(10))
  }

  @Test func slowGateTimesOutIntoOnboarding() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    let latch = Latch()
    await presentation.resolve(timeout: .milliseconds(20)) { await latch.wait() }
    #expect(presentation.phase == .onboarding)
    #expect(!store.isCompleted)
    latch.open(returning: false)
  }

  /// F05: the gate's late answer must not override the timeout's decision.
  @Test func lateGateAnswerAfterTimeoutIsIgnored() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    let latch = Latch()
    var gateCancelled = false
    await presentation.resolve(timeout: .milliseconds(20)) {
      let show = await latch.wait()
      gateCancelled = Task.isCancelled
      return show
    }
    latch.open(returning: false)
    for _ in 0..<1_000 { await Task.yield() }
    #expect(presentation.phase == .onboarding)
    #expect(!store.isCompleted)
    // The shared sync round isn't cancelled (cancelling would fail it for every joiner).
    #expect(!gateCancelled)
  }

  @Test func fastGateWinsOverTheTimeout() async {
    let store = FakeCompletionStore()
    let presentation = FirstRunPresentation(store: store)
    await presentation.resolve(timeout: .milliseconds(50)) { false }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(presentation.phase == .dismissed)
    #expect(store.isCompleted)
  }

  /// F06: a second resolve while the first is still waiting doesn't ask the gate again.
  @Test func concurrentResolveAsksTheGateOnce() async {
    let presentation = FirstRunPresentation(store: FakeCompletionStore())
    let latch = Latch()
    let first = Task { await presentation.resolve { await latch.wait() } }
    await latch.untilWaiting()
    await presentation.resolve { false }
    #expect(presentation.phase == .deciding)
    latch.open(returning: true)
    await first.value
    #expect(latch.waiters == 1)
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

// MARK: - AUR-74 / AUR-79: the app refreshes once when first run ends (dismissal or sync skip)

@MainActor
struct FirstRunPresentationFinishTests {
  @Test func dismissingAfterOnboardingCallsOnFinishedOnce() async {
    var finished: [FirstRunEnding] = []
    let presentation = FirstRunPresentation(store: FakeCompletionStore(), onFinished: { finished.append($0) })
    await presentation.resolve { true }
    presentation.model.skip()
    #expect(finished.isEmpty)  // not before "You're all set" was announced
    presentation.didAnnounce(.finished)
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .dismissed)
    #expect(finished == [.onboardingDismissed])
  }

  /// AUR-79: the gate skipped onboarding because the library already has feeds: one call, so the
  /// app refreshes them (the launch refresh may have run before sync delivered them).
  @Test func gateSkipCallsOnFinishedOnceForExistingLibrary() async {
    var finished: [FirstRunEnding] = []
    let presentation = FirstRunPresentation(store: FakeCompletionStore(), onFinished: { finished.append($0) })
    await presentation.resolve { false }
    await presentation.resolve { false }
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .dismissed)
    #expect(finished == [.skippedForExistingLibrary])
  }

  /// AUR-79: a skip answer that arrives after the timeout showed onboarding is ignored.
  @Test func lateGateSkipAfterTimeoutDoesNotCallOnFinished() async {
    var finished: [FirstRunEnding] = []
    let presentation = FirstRunPresentation(store: FakeCompletionStore(), onFinished: { finished.append($0) })
    let gate = ParkedGate()
    await presentation.resolve(timeout: .milliseconds(20)) { await gate.answer() }
    #expect(presentation.phase == .onboarding)
    gate.open(returning: false)
    await gate.untilAnswerDelivered()
    #expect(presentation.phase == .onboarding)
    #expect(finished.isEmpty)
  }

  /// AUR-79: after a timeout (and a late skip answer), dismissing onboarding still ends first run
  /// exactly once, as a dismissal.
  @Test func timeoutThenDismissalCallsOnFinishedOnceAsDismissed() async {
    var finished: [FirstRunEnding] = []
    let presentation = FirstRunPresentation(store: FakeCompletionStore(), onFinished: { finished.append($0) })
    let gate = ParkedGate()
    await presentation.resolve(timeout: .milliseconds(20)) { await gate.answer() }
    gate.open(returning: false)
    await gate.untilAnswerDelivered()
    presentation.model.skip()
    presentation.didAnnounce(.finished)
    presentation.didAnnounce(.finished)
    #expect(presentation.phase == .dismissed)
    #expect(finished == [.onboardingDismissed])
  }

  @Test func completedFirstRunNeverCallsOnFinished() async {
    var finished: [FirstRunEnding] = []
    let presentation = FirstRunPresentation(
      store: FakeCompletionStore(completed: true), onFinished: { finished.append($0) })
    await presentation.resolve { false }
    presentation.didAnnounce(.finished)
    #expect(finished.isEmpty)
  }
}

/// AUR-79 (B1): each first-run ending runs its own refresh rule. Pins the mapping the app's
/// composition uses, so an always-dismissed, always-skipped or inverted mapping fails.
@MainActor
struct FirstRunEndingRouteTests {
  @Test func onboardingDismissedRunsTheOnboardingRuleOnly() async {
    var calls: [String] = []
    await FirstRunEnding.onboardingDismissed.route(
      onboardingDismissed: { calls.append("onboardingDismissed") },
      skippedForExistingLibrary: { calls.append("skippedForExistingLibrary") })
    #expect(calls == ["onboardingDismissed"])
  }

  @Test func skippedForExistingLibraryRunsTheSkipRuleOnly() async {
    var calls: [String] = []
    await FirstRunEnding.skippedForExistingLibrary.route(
      onboardingDismissed: { calls.append("onboardingDismissed") },
      skippedForExistingLibrary: { calls.append("skippedForExistingLibrary") })
    #expect(calls == ["skippedForExistingLibrary"])
  }
}
