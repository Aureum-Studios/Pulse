import Foundation
import Observation
import Testing
@testable import Onboarding
import StarterCatalog

private struct Boom: Error {}

private func url(_ string: String) -> URL { URL(string: string)! }

private let twoFeeds = [url("https://a.com/feed"), url("https://b.com/feed")]

/// Resumes a suspended subscribe/import call from the test, so re-entrancy can be exercised.
@MainActor
private final class Gate {
  private var continuation: CheckedContinuation<Void, Never>?
  private(set) var isWaiting = false

  func wait() async {
    await withCheckedContinuation { continuation = $0; isWaiting = true }
  }

  func open() {
    isWaiting = false
    continuation?.resume()
    continuation = nil
  }

  /// Yields until a caller is parked in `wait()`; records an issue (instead of hanging) if
  /// nobody arrives.
  func untilWaiting(sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<10_000 where !isWaiting { await Task.yield() }
    if !isWaiting { Issue.record("nothing reached the gate", sourceLocation: sourceLocation) }
  }
}

/// Set from Observation's `@Sendable` onChange (called synchronously on the mutating thread).
private final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var raw = false
  var value: Bool { lock.withLock { raw } }
  func set() { lock.withLock { raw = true } }
}

// MARK: - Copy (AC: welcome explains magazine-for-your-feeds; iCloud, no third-party account)

struct OnboardingCopyTests {
  @Test func welcomeCopyIsExact() {
    #expect(OnboardingCopy.welcomeTitle == "Welcome to Pulse")
    #expect(OnboardingCopy.welcomeBody == "Pulse turns the sites and feeds you follow into a magazine for your feeds: a calm, readable front page that updates itself.")
  }

  @Test func syncMessageIsICloudWithNoThirdPartyAccount() {
    #expect(OnboardingCopy.syncMessage == "Your subscriptions sync across your devices with iCloud. No account to create, no sign-in.")
  }

  @Test func loadingAndFailureCopyIsExact() {
    #expect(OnboardingCopy.loadingTitle == "Loading your first feeds…")
    #expect(OnboardingCopy.loadingProgress(attempted: 2, total: 3) == "2 of 3 feeds")
    #expect(OnboardingCopy.loadingProgress(attempted: 3, total: 3, failed: 2) == "3 of 3 feeds · 2 couldn’t be added")
    #expect(OnboardingCopy.finishedAnnouncement == "You’re all set")
    #expect(OnboardingCopy.allFailedTitle == "Couldn’t load any feeds")
    #expect(OnboardingCopy.allFailedBody == "Check your connection or the address, then try again. You can also skip and add feeds later.")
    #expect(OnboardingCopy.retryTitle == "Try again")
  }
}

// MARK: - Choices (AC: starter and OPML equally prominent; Paste URL / skip visible)

struct OnboardingChoiceTests {
  @Test func starterAndOPMLAreTheEquallyProminentPrimaries() {
    #expect(OnboardingChoice.allCases.filter { $0.prominence == .primary } == [.starter, .importOPML])
  }

  @Test func pasteURLAndSkipAreVisibleSecondaries() {
    #expect(OnboardingChoice.allCases == [.starter, .importOPML, .pasteURL, .skip])
    #expect(OnboardingChoice.allCases.filter { $0.prominence == .secondary } == [.pasteURL, .skip])
  }

  @Test func titlesAreExact() {
    #expect(OnboardingChoice.allCases.map(\.title) == ["Pick starter topics", "Import OPML", "Paste a URL", "Skip for now"])
  }

  @Test func symbolsAreExact() {
    #expect(OnboardingChoice.allCases.map(\.symbol) == ["square.grid.2x2", "square.and.arrow.down", "link", "arrow.right"])
  }
}

// MARK: - Progress value (AC: progress while first feeds load)

struct FirstFeedsProgressTests {
  @Test func tracksAttemptedAndSucceededSeparately() {
    let progress = FirstFeedsProgress(attempted: 2, succeeded: 1, total: 4)
    #expect(progress.attempted == 2)
    #expect(progress.succeeded == 1)
    #expect(progress.failed == 1)
    #expect(progress.fraction == 0.5)
  }

  @Test func indeterminateHasNoFraction() {
    #expect(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil).fraction == nil)
  }

  @Test func detailShowsAttemptedOfTotalMatchingTheBar() {
    let progress = FirstFeedsProgress(attempted: 2, succeeded: 2, total: 3)
    #expect(progress.detail == "2 of 3 feeds")
    #expect(progress.fraction == 2.0 / 3.0)
  }

  @Test func detailAddsSeparateFailureCount() {
    #expect(FirstFeedsProgress(attempted: 3, succeeded: 1, total: 3).detail == "3 of 3 feeds · 2 couldn’t be added")
  }

  @Test func indeterminateHasNoDetail() {
    #expect(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil).detail == nil)
  }

  @Test func announcesOnStartEveryFifthFeedAndCompletion() {
    let announced = (0...12).filter { FirstFeedsProgress(attempted: $0, succeeded: $0, total: 12).shouldAnnounce }
    #expect(announced == [0, 5, 10, 12])
    #expect(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil).shouldAnnounce)
  }

  @Test func announceEveryIsFive() {
    #expect(FirstFeedsProgress.announceEvery == 5)
  }

  @Test func emptyLoadIsNotShownAsDone() {
    #expect(FirstFeedsProgress(attempted: 0, succeeded: 0, total: 0).fraction == 0)
  }
}

// MARK: - State machine

@MainActor
struct OnboardingModelTests {
  @Test func startsOnWelcome() {
    #expect(OnboardingModel().step == .welcome)
  }

  @Test func skipFinishesWithoutLoading() {
    let model = OnboardingModel()
    model.skip()
    #expect(model.step == .finished)
  }

  @Test func starterFeedsStepThroughDeterminateProgressThenFinish() async {
    let model = OnboardingModel()
    var stepsSeenBySubscribe: [OnboardingStep] = []
    let started = await model.loadFirstFeeds(twoFeeds) { _ in stepsSeenBySubscribe.append(model.step) }
    #expect(started)
    #expect(stepsSeenBySubscribe == [
      .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: 2)),
      .loading(FirstFeedsProgress(attempted: 1, succeeded: 1, total: 2)),
    ])
    #expect(model.step == .finished)
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 2, succeeded: 2, total: 2))
    #expect(model.failedCount == 0)
  }

  @Test func subscribesStarterSelectionInOrder() async {
    let catalog = StarterCatalog(categories: [
      StarterCategory(id: "tech", name: LocalizedText(["en": "Tech"]), feeds: [
        StarterFeed(feedURL: twoFeeds[0], title: "A"),
        StarterFeed(feedURL: twoFeeds[1], title: "B"),
      ]),
    ])
    var selection = StarterCatalogSelection(catalog: catalog)
    selection.select("tech")
    let model = OnboardingModel()
    var subscribed: [URL] = []
    await model.loadFirstFeeds(selection.feedsToSubscribe.map(\.feedURL)) { subscribed.append($0) }
    #expect(subscribed == twoFeeds)
  }

  @Test func partialFailureFinishesAndCountsFailures() async {
    let model = OnboardingModel()
    await model.loadFirstFeeds(twoFeeds) { if $0.host == "a.com" { throw Boom() } }
    #expect(model.step == .finished)
    #expect(model.failedCount == 1)
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 2, succeeded: 1, total: 2))
  }

  @Test func allFailedShowsExplanationNotFinished() async {
    let model = OnboardingModel()
    await model.loadFirstFeeds(twoFeeds) { _ in throw Boom() }
    #expect(model.step == .allFailed(FirstFeedsProgress(attempted: 2, succeeded: 0, total: 2)))
    #expect(model.failedCount == 2)
  }

  @Test func retryAfterAllFailedReturnsToWelcomeAndResetsFailures() async {
    let model = OnboardingModel()
    await model.loadFirstFeeds(twoFeeds) { _ in throw Boom() }
    model.retry()
    #expect(model.step == .welcome)
    #expect(model.failedCount == 0)
    #expect(model.lastProgress == nil)
  }

  @Test func secondLoadAfterRetryResetsFailedCount() async {
    let model = OnboardingModel()
    await model.loadFirstFeeds(twoFeeds) { _ in throw Boom() }
    model.retry()
    await model.loadFirstFeeds(twoFeeds) { _ in }
    #expect(model.failedCount == 0)
    #expect(model.step == .finished)
  }

  @Test func secondOpaqueLoadAfterRetryResetsFailedCount() async {
    let model = OnboardingModel()
    await model.runFirstLoad { throw Boom() }
    #expect(model.step == .allFailed(FirstFeedsProgress(attempted: 1, succeeded: 0, total: nil)))
    model.retry()
    await model.runFirstLoad {}
    #expect(model.failedCount == 0)
    #expect(model.step == .finished)
  }

  @Test func skipIsAllowedFromAllFailed() async {
    let model = OnboardingModel()
    await model.runFirstLoad { throw Boom() }
    model.skip()
    #expect(model.step == .finished)
  }

  @Test func opaqueLoadShowsIndeterminateProgressThenFinishes() async {
    let model = OnboardingModel()
    var stepDuringWork: OnboardingStep?
    let started = await model.runFirstLoad { stepDuringWork = model.step }
    #expect(started)
    #expect(stepDuringWork == .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil)))
    #expect(model.step == .finished)
  }

  @Test func emptyLoadDoesNotStart() async {
    let model = OnboardingModel()
    let started = await model.loadFirstFeeds([]) { _ in }
    #expect(!started)
    #expect(model.step == .welcome)
  }

  // Item 1: re-entrancy and start-after-finish guards.

  @Test func secondLoadWhileLoadingIsRejected() async {
    let model = OnboardingModel()
    let gate = Gate()
    let first = Task { await model.loadFirstFeeds([twoFeeds[0]]) { _ in await gate.wait() } }
    await gate.untilWaiting()
    var secondRan = false
    let secondStarted = await model.runFirstLoad { secondRan = true }
    #expect(!secondStarted)
    #expect(!secondRan)
    #expect(model.step == .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: 1)))
    gate.open()
    #expect(await first.value)
    #expect(model.step == .finished)
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 1, succeeded: 1, total: 1))
  }

  @Test func loadAfterFinishOrSkipIsRejected() async {
    let finished = OnboardingModel()
    await finished.runFirstLoad {}
    var ran = false
    #expect(!(await finished.loadFirstFeeds(twoFeeds) { _ in ran = true }))
    #expect(!(await finished.runFirstLoad { ran = true }))

    let skipped = OnboardingModel()
    skipped.skip()
    #expect(!(await skipped.loadFirstFeeds(twoFeeds) { _ in ran = true }))
    #expect(!ran)
    #expect(skipped.step == .finished)
  }

  // AUR-70 r1: Skip is honoured while loading (first run never traps the user behind a slow
  // network). The in-flight request finishes in the background; nothing after it runs.
  @Test func skipWhileLoadingFinishesAtOnce() async {
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task { await model.runFirstLoad { await gate.wait() } }
    await gate.untilWaiting()
    model.skip()
    #expect(model.step == .finished)
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  @Test func skipWhileLoadingStarterFeedsStopsTheRest() async {
    let model = OnboardingModel()
    let gate = Gate()
    var subscribed: [URL] = []
    let urls = [URL(string: "https://a.example/feed")!, URL(string: "https://b.example/feed")!]
    let load = Task {
      await model.loadFirstFeeds(urls) { url in
        await gate.wait()
        subscribed.append(url)
      }
    }
    await gate.untilWaiting()
    model.skip()
    #expect(model.step == .finished)
    gate.open()
    _ = await load.value
    #expect(subscribed == [urls[0]])
    #expect(model.step == .finished)
  }

  @Test func skipWhileLoadingIsNotUndoneByCancellation() async {
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task { await model.runFirstLoad { await gate.wait() } }
    await gate.untilWaiting()
    model.skip()
    load.cancel()
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  // r2: a request that fails (or is cancelled) after Skip must not reopen first run on
  // "Couldn't load any feeds" or welcome.
  @Test func requestFailingAfterSkipStaysFinished() async {
    struct Boom: Error {}
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task {
      await model.runFirstLoad {
        await gate.wait()
        throw Boom()
      }
    }
    await gate.untilWaiting()
    model.skip()
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  @Test func starterRequestFailingAfterSkipStaysFinished() async {
    struct Boom: Error {}
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task {
      await model.loadFirstFeeds([URL(string: "https://a.example/feed")!]) { _ in
        await gate.wait()
        throw Boom()
      }
    }
    await gate.untilWaiting()
    model.skip()
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  @Test func cancellationErrorAfterSkipStaysFinished() async {
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task {
      await model.runFirstLoad {
        await gate.wait()
        throw CancellationError()
      }
    }
    await gate.untilWaiting()
    model.skip()
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  // Item 2: cancellation returns to welcome.

  @Test func cancellationErrorReturnsToWelcome() async {
    let model = OnboardingModel()
    await model.runFirstLoad { throw CancellationError() }
    #expect(model.step == .welcome)
    #expect(model.failedCount == 0)
  }

  @Test func taskCancellationStopsLoopAndReturnsToWelcome() async {
    let model = OnboardingModel()
    var subscribed: [URL] = []
    let gate = Gate()
    let load = Task {
      await model.loadFirstFeeds(twoFeeds) { feedURL in
        subscribed.append(feedURL)
        await gate.wait()
      }
    }
    await gate.untilWaiting()
    load.cancel()
    gate.open()
    _ = await load.value
    #expect(subscribed == [twoFeeds[0]])
    #expect(model.step == .welcome)
    #expect(model.lastProgress == nil)
  }

  // Item 4: single @Observable state machine.

  @Test func stepChangesAreObservable() {
    let model = OnboardingModel()
    let changed = Flag()
    withObservationTracking { _ = model.step } onChange: { changed.set() }
    model.skip()
    #expect(changed.value)
  }

  // r2: retry() is a no-op outside allFailed.

  @Test func retryFromWelcomeDoesNothing() {
    let model = OnboardingModel()
    let changed = Flag()
    withObservationTracking { _ = model.step; _ = model.lastProgress } onChange: { changed.set() }
    model.retry()
    #expect(model.step == .welcome)
    #expect(!changed.value)
  }

  @Test func retryWhileLoadingDoesNothing() async {
    let model = OnboardingModel()
    let gate = Gate()
    let load = Task { await model.runFirstLoad { await gate.wait() } }
    await gate.untilWaiting()
    model.retry()
    #expect(model.step == .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil)))
    gate.open()
    _ = await load.value
    #expect(model.step == .finished)
  }

  @Test func retryFromFinishedDoesNothing() async {
    let model = OnboardingModel()
    await model.runFirstLoad {}
    model.retry()
    #expect(model.step == .finished)
    #expect(model.lastProgress == FirstFeedsProgress(attempted: 1, succeeded: 1, total: nil))
  }

  // r2: Task cancellation at each check point ends on welcome with no progress.

  @Test func cancelledBeforeFirstSubscribeSubscribesNothing() async {
    let model = OnboardingModel()
    var subscribed: [URL] = []
    withUnsafeCurrentTask { $0?.cancel() }
    await model.loadFirstFeeds(twoFeeds) { subscribed.append($0) }
    #expect(subscribed.isEmpty)
    #expect(model.step == .welcome)
    #expect(model.lastProgress == nil)
  }

  @Test func cancelledDuringLastSubscribeReturnsToWelcome() async {
    let model = OnboardingModel()
    await model.loadFirstFeeds([twoFeeds[0]]) { _ in withUnsafeCurrentTask { $0?.cancel() } }
    #expect(model.step == .welcome)
    #expect(model.lastProgress == nil)
  }

  @Test func cancelledDuringOpaqueWorkReturnsToWelcome() async {
    let model = OnboardingModel()
    await model.runFirstLoad { withUnsafeCurrentTask { $0?.cancel() } }
    #expect(model.step == .welcome)
    #expect(model.lastProgress == nil)
  }

  // r3: announcements are built per step transition.

  @Test func announcementForEachStep() {
    #expect(OnboardingCopy.announcement(for: .welcome) == nil)
    #expect(OnboardingCopy.announcement(for: .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: 12))) == "0 of 12 feeds")
    #expect(OnboardingCopy.announcement(for: .loading(FirstFeedsProgress(attempted: 3, succeeded: 3, total: 12))) == nil)
    #expect(OnboardingCopy.announcement(for: .loading(FirstFeedsProgress(attempted: 5, succeeded: 4, total: 12))) == "5 of 12 feeds · 1 couldn’t be added")
    #expect(OnboardingCopy.announcement(for: .loading(FirstFeedsProgress(attempted: 0, succeeded: 0, total: nil))) == "Loading your first feeds…")
    #expect(OnboardingCopy.announcement(for: .allFailed(FirstFeedsProgress(attempted: 2, succeeded: 0, total: 2))) == "Couldn’t load any feeds")
    #expect(OnboardingCopy.announcement(for: .finished) == "You’re all set")
  }

  /// The final loading tick and `complete()` happen with no suspension in between, so the view
  /// may never render it; completion is announced from the `.finished` / `.allFailed` step.
  @Test func completionIsAnnouncedFromTheTerminalStep() async {
    let done = OnboardingModel()
    await done.loadFirstFeeds(twoFeeds) { _ in }
    #expect(OnboardingCopy.announcement(for: done.step) == "You’re all set")

    let failed = OnboardingModel()
    await failed.loadFirstFeeds(twoFeeds) { _ in throw Boom() }
    #expect(OnboardingCopy.announcement(for: failed.step) == "Couldn’t load any feeds")
  }
}
